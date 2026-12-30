-- Candidate: provider-verified cover on creation and one-time initial
-- reading status. Apply only after disposable tests + explicit approval.
-- Existing records keep their manual cover/status; old protections get no
-- pending initial-status marker. No data backfill, date, event or diary write.
begin;
set local lock_timeout='5s';

alter table miauboxd_private.miauyomi_native_protection
 add column initial_status_pending boolean not null default false;
alter table miauboxd_private.miauyomi_native_protection
 alter column initial_status_pending set default true;
grant update(initial_status_pending) on miauboxd_private.miauyomi_native_protection
 to miauboxd_native_add_writer;

-- Mirror the Edge allowlist. Never use a client-provided source locator;
-- only authenticated exact provider metadata written by its verifier.
create function miauboxd_private.native_verified_poster(meta jsonb,provider text,catalog_id text)
returns text language plpgsql immutable set search_path='' as $fn$
declare raw text;
begin
 if provider is null or catalog_id is null or catalog_id !~ '^[1-9][0-9]{0,9}$'
    or jsonb_typeof(meta->'poster') is distinct from 'string'
 then return ''; end if;
 raw:=meta->>'poster';
 if raw is null or length(raw)>512 or raw='' then return ''; end if;
 if provider='anilist' and raw ~ (
    '^https://s4[.]anilist[.]co/file/anilistcdn/media/manga/cover/(large|medium|extraLarge)/(b|bx|n|nx)?'
    ||catalog_id||'(-[A-Za-z0-9_-]{1,128})?[.](jpg|jpeg|png|webp)$') then return raw;
 elsif provider='mal' and raw ~
    '^https://cdn[.]myanimelist[.]net/images/manga/[1-9][0-9]{0,9}/[1-9][0-9]{0,9}[.](jpg|jpeg|png|webp)$' then return raw;
 elsif provider='kitsu' and raw ~ (
    '^https://media[.]kitsu[.](app|io)/manga/(poster_images/)?'
    ||catalog_id||'/(large|medium)[.](jpg|jpeg|png|webp)$') then return raw;
 end if;
 return '';
end
$fn$;
revoke all on function miauboxd_private.native_verified_poster(jsonb,text,text)
 from public,anon,authenticated,service_role;
grant execute on function miauboxd_private.native_verified_poster(jsonb,text,text)
 to miauboxd_native_add_writer;

-- Append the poster to new records only. Existing branch of commit_add
-- is untouched, so user's previous or deliberately empty cover is kept.
do $native_poster_patch$
declare
 body text:=pg_get_functiondef('miauboxd_private.native_entry(jsonb,text,text)'::regprocedure);
 anchor constant text:='''source'',src,''externalIds'',ids,''sourceUrl'','''',''poster'','''',''releaseYear'','''',';
 replacement constant text:='''source'',src,''externalIds'',ids,''sourceUrl'','''',''poster'',miauboxd_private.native_verified_poster(meta,provider,catalog_id),''releaseYear'','''',';
 expected text;
begin
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor)
 then raise exception 'Unexpected native_entry cover anchor'; end if;
 expected:=md5(replace(body,anchor,replacement));
 execute replace(body,anchor,replacement);
 if md5(pg_get_functiondef('miauboxd_private.native_entry(jsonb,text,text)'::regprocedure)) is distinct from expected
 then raise exception 'Native cover postflight mismatch'; end if;
end
$native_poster_patch$;

-- The helper reads only the current owner/link's first catalog summary;
-- it never reads raw labels, dates or source locators.
grant select(user_id,link_id,catalog_revision) on miauboxd_private.miauyomi_link_catalog
 to miauboxd_native_add_writer;
grant select(user_id,link_id,catalog_revision,imported_read) on miauboxd_private.miauyomi_catalog_chapters
 to miauboxd_native_add_writer;
create policy native_initial_status_catalog_own on miauboxd_private.miauyomi_link_catalog
 for select to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid()));
create policy native_initial_status_chapters_own on miauboxd_private.miauyomi_catalog_chapters
 for select to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid()));

create function miauboxd_private.native_initial_status_after_catalog(p_link_id uuid,p_revision bigint)
returns void language plpgsql volatile security definer set search_path='' as $fn$
declare
 owner_id uuid;
 row_id text;
 protection record;
 parent_revision bigint;
 parent_payload jsonb;
 docs jsonb;
 row_entry jsonb;
 row_index integer;
 n integer;
 next_revision bigint;
 generation_before text;
begin
 if p_revision is distinct from 1 then return; end if;
 owner_id:=miauboxd_private.lock_miauyomi_progress('miauyomi','miauboxd_miauyomi_catalog_finalize_v1');
 perform miauboxd_private.miauyomi_require_active_link(owner_id,p_link_id);
 select l.record_id into row_id from miauboxd_private.miauyomi_work_links l
 where l.user_id=owner_id and l.link_id=p_link_id and l.retired_at is null;
 if not found then raise sqlstate 'PT409' using message='Monitor link unavailable'; end if;
 select p.incarnation_id,p.created_revision into protection
 from miauboxd_private.miauyomi_native_protection p
 where p.user_id=owner_id and p.record_id=row_id
   and p.retired_at is null and p.lineage_epoch=1 and p.initial_status_pending
   and exists(select 1 from miauboxd_private.miauyomi_native_receipts r
      where r.user_id=owner_id and r.request_id=p.request_id and r.link_id=p_link_id)
 for update;
 if not found then return; end if;

 -- First successful catalog decides this one-time intent, even with no reads
 -- or if the library was edited meanwhile. Never retry to overwrite a choice.
 update miauboxd_private.miauyomi_native_protection p set initial_status_pending=false
 where p.user_id=owner_id and p.record_id=row_id
   and p.incarnation_id=protection.incarnation_id and p.lineage_epoch=1 and p.initial_status_pending;
 if not exists(select 1 from miauboxd_private.miauyomi_link_catalog c
    where c.user_id=owner_id and c.link_id=p_link_id and c.catalog_revision=1)
   or not exists(select 1 from miauboxd_private.miauyomi_catalog_chapters c
    where c.user_id=owner_id and c.link_id=p_link_id and c.catalog_revision=1 and c.imported_read)
 then return; end if;
 select b.revision,b.payload into parent_revision,parent_payload from public.miau_backups b
 where b.user_id=owner_id and b.app_id='miauboxd' for update;
 if parent_revision is distinct from protection.created_revision then return; end if;
 select b.entries into docs from miauboxd_private.backup_books b
 where b.user_id=owner_id and b.app_id='miauboxd';
 if docs is null then return; end if;
 perform miauboxd_private.native_assert_snapshot(parent_payload,docs);
 select count(*) into n from jsonb_array_elements(docs) x
 where x->'entry'->>'id'=row_id and x->'entry'->>'incarnation_id'=protection.incarnation_id;
 if n<>1 then return; end if;
 select (x.ordinality-1)::integer,x.value->'entry' into row_index,row_entry
 from jsonb_array_elements(docs) with ordinality x(value,ordinality)
 where x.value->'entry'->>'id'=row_id and x.value->'entry'->>'incarnation_id'=protection.incarnation_id;
 if row_entry->>'status' is distinct from 'planned'
   or row_entry->'progress' is distinct from '0'::jsonb
   or row_entry->'total' is distinct from '0'::jsonb
   or row_entry->'rating' is distinct from '0'::jsonb
   or row_entry->>'review' is distinct from ''
   or row_entry->'history' is distinct from '[]'::jsonb
 then return; end if;
 generation_before:=miauboxd_private.miauyomi_saved_generation(owner_id,row_id);
 if generation_before is null then raise sqlstate 'PT409' using message='Monitor edition unavailable'; end if;

 -- Revision trigger is the sole parent CAS; payload itself is unchanged.
 update public.miau_backups b set payload=parent_payload
 where b.user_id=owner_id and b.app_id='miauboxd' and b.revision=parent_revision
 returning b.revision into next_revision;
 if next_revision is distinct from parent_revision+1 then
   raise sqlstate 'PT409' using message='Monitor snapshot changed'; end if;
 update miauboxd_private.backup_books b
 set entries=jsonb_set(docs,array[row_index::text,'entry','status'],'"active"'::jsonb,false)
 where b.user_id=owner_id and b.app_id='miauboxd' and b.entries=docs;
 if not found or miauboxd_private.miauyomi_saved_generation(owner_id,row_id) is distinct from generation_before
 then raise sqlstate 'PT409' using message='Monitor edition changed'; end if;
 perform miauboxd_private.miauyomi_require_active_link(owner_id,p_link_id);
end
$fn$;
grant create on schema miauboxd_private to miauboxd_native_add_writer;
alter function miauboxd_private.native_initial_status_after_catalog(uuid,bigint)
 owner to miauboxd_native_add_writer;
revoke create on schema miauboxd_private from miauboxd_native_add_writer;
revoke all on function miauboxd_private.native_initial_status_after_catalog(uuid,bigint)
 from public,anon,authenticated,service_role;
grant execute on function miauboxd_private.native_initial_status_after_catalog(uuid,bigint)
 to miauboxd_miauyomi_progress_writer;

-- Protected parent may advance revision from the validated catalog finalize
-- only with identical payload. Existing route and protection rules remain.
do $native_status_parent_patch$
declare
 body text:=pg_get_functiondef('miauboxd_private.native_parent_guard()'::regprocedure);
 anchor constant text:=$old$
 if tg_op='UPDATE' and (old.user_id,old.app_id) is distinct from (new.user_id,new.app_id) then raise insufficient_privilege; end if;
$old$;
 replacement constant text:=$new$
 if tg_op='UPDATE' and (old.user_id,old.app_id) is distinct from (new.user_id,new.app_id) then raise insufficient_privilege; end if;
 if tg_op='UPDATE' and current_setting('request.path',true)='/rpc/miauboxd_miauyomi_catalog_finalize_v1' then
  if new.payload is distinct from old.payload then raise insufficient_privilege; end if;
  return new;
 end if;
$new$;
 expected text;
begin
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor)
 then raise exception 'Unexpected native parent guard anchor'; end if;
 expected:=md5(replace(body,anchor,replacement));
 execute replace(body,anchor,replacement);
 if md5(pg_get_functiondef('miauboxd_private.native_parent_guard()'::regprocedure)) is distinct from expected
 then raise exception 'Native status parent guard postflight mismatch'; end if;
end
$native_status_parent_patch$;

-- Invoke after the actual first catalog is finalized, inside the same owner
-- transaction. Exact idempotent finalize replay returns before this hook.
do $native_status_finalize_patch$
declare
 body text:=pg_get_functiondef('public.miauboxd_miauyomi_catalog_finalize_v1(uuid,uuid)'::regprocedure);
 anchor constant text:='return jsonb_build_object(''catalog_revision'', next_rev, ''total_chapters'', batch.total_chapters);';
 replacement constant text:=$new$perform miauboxd_private.native_initial_status_after_catalog(p_link_id,next_rev);
  return jsonb_build_object('catalog_revision', next_rev, 'total_chapters', batch.total_chapters);$new$;
 expected text;
begin
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor)
 then raise exception 'Unexpected native catalog finalize anchor'; end if;
 expected:=md5(replace(body,anchor,replacement));
 execute replace(body,anchor,replacement);
 if md5(pg_get_functiondef('public.miauboxd_miauyomi_catalog_finalize_v1(uuid,uuid)'::regprocedure)) is distinct from expected
 then raise exception 'Native catalog finalize postflight mismatch'; end if;
end
$native_status_finalize_patch$;
commit;
