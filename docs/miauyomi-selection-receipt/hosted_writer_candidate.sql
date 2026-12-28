-- Proposed hosted-shaped writer migration. DO NOT deploy without approval.
-- Apply after the three monitor contracts and link projection in an authorized
-- maintenance window; activation gate stays OFF. Existing v60 trigger/body
-- must match the read-only hosted inventory. CI exercises this exact file.
begin;
set local createrole_self_grant = 'set,inherit';

create table miauboxd_private.miauyomi_work_generation (
  user_id uuid not null,
  record_id text not null,
  generation bigint not null check (generation > 0),
  edition_signature bytea,
  incarnation_id text,
  primary key (user_id, record_id)
);
alter table miauboxd_private.miauyomi_work_generation enable row level security;
revoke all on miauboxd_private.miauyomi_work_generation from public, anon, authenticated, service_role;
grant select on miauboxd_private.miauyomi_work_generation
  to miauboxd_match_reader, miauboxd_miauyomi_progress_writer,
    miauboxd_miauyomi_projection_reader;
create policy generation_own on miauboxd_private.miauyomi_work_generation
 for select to miauboxd_match_reader, miauboxd_miauyomi_progress_writer,
   miauboxd_miauyomi_projection_reader
 using (user_id = (select miauboxd_private.monitor_uid()));

-- The shared parent table is not a monitor table. The only parent trigger
-- is a row-level DELETE of an actual Miauboxd backup. Other apps do not
-- run this function. The v60 writer acquires the same lock before CAS.
create function miauboxd_private.miauyomi_generation_lock_row()
returns trigger language plpgsql security definer set search_path = '' as $fn$
declare owner_id uuid;
begin
  if tg_op = 'DELETE' then owner_id := old.user_id;
  else
    owner_id := new.user_id;
    if tg_op = 'UPDATE' and old.user_id is distinct from new.user_id then
      raise insufficient_privilege;
    end if;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(owner_id::text, 2587396104));
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$fn$;

-- Monotonic per record, including tombstones. No owner-level "bump everything"
-- toy generation; nonidentity fields and unrelated records do not stale links.
create function miauboxd_private.reconcile_miauyomi_generation(owner_id uuid, entries jsonb)
returns void language plpgsql security definer set search_path = '' as $fn$
begin
  if jsonb_typeof(entries) is distinct from 'array' then raise invalid_parameter_value; end if;
  -- Missing IDs become retained tombstones; an absent->present transition
  -- increments rather than resetting. Duplicate/malformed IDs are fail closed.
  update miauboxd_private.miauyomi_work_generation g
  set edition_signature = null, incarnation_id = null, generation = g.generation + 1
  where g.user_id = owner_id and g.edition_signature is not null
    and not exists (
      select 1 from jsonb_array_elements(entries) x
      where jsonb_typeof(x->'entry'->'id') = 'string'
        and x->'entry'->>'id' = g.record_id
    );
  with record_rows as (
    select x->'entry' as entry
    from jsonb_array_elements(entries) x
    where jsonb_typeof(x->'entry'->'id') = 'string'
      and length(x->'entry'->>'id') between 1 and 256
  ), groups as (
    select entry->>'id' as record_id, count(*) as occurrences,
      (jsonb_agg(entry)->0) as entry
    from record_rows group by entry->>'id'
  ), signatures as (
    -- The writer retains the ID supplied by the local record across CAS.
    -- A legacy or malformed snapshot must never inherit the previous ID.
    select record_id, case
      when occurrences = 1 and entry->>'kind' = 'book'
        and length(entry->>'incarnation_id') = 36
        and entry->>'incarnation_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
      then sha256(convert_to(jsonb_build_array(
        entry->'id', entry->'incarnation_id', entry->'kind', entry->'title', entry->'bookAuthor',
        entry->'source', entry->'bookPublisher', entry->'bookLanguage',
        entry->'releaseYear', entry->'externalIds', entry->'bookIsbn',
        entry->'bookFanfic', entry->'platforms'
      )::text,'UTF8')) end as sig,
      entry->>'incarnation_id' as incarnation_id
    from groups
  )
  insert into miauboxd_private.miauyomi_work_generation as g
    (user_id, record_id, generation, edition_signature, incarnation_id)
  select owner_id, record_id, 1, sig, case when sig is not null then incarnation_id end from signatures
  on conflict (user_id, record_id) do update
    set generation = g.generation + 1, edition_signature = excluded.edition_signature,
      incarnation_id = excluded.incarnation_id
    where g.edition_signature is distinct from excluded.edition_signature;
end
$fn$;

create function miauboxd_private.miauyomi_generation_after_books()
returns trigger language plpgsql security definer set search_path = '' as $fn$
begin
  if tg_op = 'DELETE' then
    perform miauboxd_private.reconcile_miauyomi_generation(old.user_id, '[]'::jsonb);
  else
    if tg_op = 'UPDATE' and old.user_id is distinct from new.user_id then
      raise insufficient_privilege;
    end if;
    perform miauboxd_private.reconcile_miauyomi_generation(new.user_id, new.entries);
  end if;
  return null;
end
$fn$;

create function miauboxd_private.miauyomi_generation_no_truncate()
returns trigger language plpgsql security invoker set search_path = '' as $fn$
begin
  raise insufficient_privilege using message = 'Generation fence: truncate forbidden';
end
$fn$;

revoke all on function miauboxd_private.miauyomi_generation_lock_row(),
  miauboxd_private.reconcile_miauyomi_generation(uuid,jsonb),
  miauboxd_private.miauyomi_generation_after_books(),
  miauboxd_private.miauyomi_generation_no_truncate()
  from public, anon, authenticated, service_role;

-- Snapshot seeding and trigger installation are atomic. Rows with no
-- incarnation_id remain unavailable. This is not an activation.
lock table public.miau_backups, miauboxd_private.backup_books in share row exclusive mode;
select miauboxd_private.reconcile_miauyomi_generation(b.user_id,b.entries)
 from miauboxd_private.backup_books b;
create trigger miauyomi_generation_parent_delete
 before delete on public.miau_backups
 for each row when (old.app_id = 'miauboxd')
 execute function miauboxd_private.miauyomi_generation_lock_row();
create trigger miauyomi_generation_books_lock
 before insert or update or delete on miauboxd_private.backup_books
 for each row execute function miauboxd_private.miauyomi_generation_lock_row();
create trigger miauyomi_generation_books_reconcile
 after insert or update or delete on miauboxd_private.backup_books
 for each row execute function miauboxd_private.miauyomi_generation_after_books();
create trigger miauyomi_generation_books_no_truncate
 before truncate on miauboxd_private.backup_books
 for each statement execute function miauboxd_private.miauyomi_generation_no_truncate();

-- Install the real repository v60 writer body separately, with a dedicated
-- no-login, no-bypass role. Direct sidecar mutation by clients is denied.
create role miauboxd_books_monitor_writer nologin noinherit nobypassrls;
grant usage on schema miau_oauth_private, miauboxd_private to miauboxd_books_monitor_writer;
grant execute on function miauboxd_private.monitor_uid(),miauboxd_private.monitor_jwt(),miau_oauth_private.app_allowed(text),
  miauboxd_private.books_client(), miauboxd_private.split_backup_documents(jsonb)
  to miauboxd_books_monitor_writer;
revoke insert,update,delete,truncate on miauboxd_private.backup_books
 from public, anon, authenticated, service_role;
grant select,insert,update,delete on miauboxd_private.backup_books to miauboxd_books_monitor_writer;
create policy monitor_writer_books on miauboxd_private.backup_books
 for all to miauboxd_books_monitor_writer
 using (user_id = (select miauboxd_private.monitor_uid()) and app_id='miauboxd' and miau_oauth_private.app_allowed('miauboxd'))
 with check (user_id = (select miauboxd_private.monitor_uid()) and app_id='miauboxd' and miau_oauth_private.app_allowed('miauboxd'));
grant select,insert,update on public.miau_backups to miauboxd_books_monitor_writer;
create policy monitor_writer_parent on public.miau_backups
 for all to miauboxd_books_monitor_writer
 using (user_id = (select miauboxd_private.monitor_uid()) and app_id='miauboxd' and miau_oauth_private.app_allowed('miauboxd'))
 with check (user_id = (select miauboxd_private.monitor_uid()) and app_id='miauboxd' and miau_oauth_private.app_allowed('miauboxd'));

-- Preserve the genuine existing revision trigger; never install the fixture
-- trigger on hosted databases. Abort on a missing/wrong-shaped v60 writer.
do $patch$
declare
  body text;
  guard constant text := 'if owner_id is null or not coalesce(miauboxd_private.books_client(), false) then';
  cas_anchor constant text := 'if expected_revision < 0';
  uid_anchor constant text := 'owner_id uuid := auth.uid();';
  proc_id regprocedure := 'public.miauboxd_books_backup_upload(jsonb,bigint)'::regprocedure;
begin
  if not exists (select 1 from pg_trigger t
     where t.tgrelid='public.miau_backups'::regclass
       and t.tgname='miau_backup_revision' and t.tgenabled in ('O','A')
       and t.tgfoid='public.miau_backup_revision()'::regprocedure)
    or (select prosecdef from pg_proc where oid=proc_id)
  then raise exception 'Unexpected existing revision/writer; stop for review'; end if;
  body := pg_get_functiondef(proc_id);
  if (length(body)-length(replace(body,guard,''))) <> length(guard)
     or (length(body)-length(replace(body,cas_anchor,''))) <> length(cas_anchor)
     or (length(body)-length(replace(body,uid_anchor,''))) <> length(uid_anchor)
  then raise exception 'Unexpected v60 writer body; stop for review'; end if;
  body := replace(body, guard, 'if owner_id is null or not coalesce(miauboxd_private.books_client(), false)'
      || ' or miau_oauth_private.app_allowed(''miauboxd'') is not true'
      || ' or current_setting(''request.path'', true) is distinct from ''/rpc/miauboxd_books_backup_upload'''
      || ' or current_setting(''request.method'', true) is distinct from ''POST'' then');
  body := replace(body, cas_anchor,
      'perform pg_advisory_xact_lock(hashtextextended(owner_id::text, 2587396104)); '
      || cas_anchor);
  body := replace(body, uid_anchor,
    'owner_id uuid := miauboxd_private.monitor_uid();');
  execute body;
end
$patch$;
alter function public.miauboxd_books_backup_upload(jsonb,bigint) security definer;
grant usage, create on schema public to miauboxd_books_monitor_writer;
alter function public.miauboxd_books_backup_upload(jsonb,bigint) owner to miauboxd_books_monitor_writer;
revoke create on schema public from miauboxd_books_monitor_writer;
revoke all on function public.miauboxd_books_backup_upload(jsonb,bigint)
 from public, anon, service_role;
grant execute on function public.miauboxd_books_backup_upload(jsonb,bigint) to authenticated;

-- One private deployment gate. No client, worker, or service_role may
-- enable it. Missing row or FALSE means generation is not exposed.
create table miauboxd_private.miauyomi_generation_gate (
 singleton boolean primary key check (singleton),
 enabled boolean not null default false
);
insert into miauboxd_private.miauyomi_generation_gate(singleton) values(true);
alter table miauboxd_private.miauyomi_generation_gate enable row level security;
revoke all on miauboxd_private.miauyomi_generation_gate from public, anon, authenticated, service_role;
grant select on miauboxd_private.miauyomi_generation_gate
 to miauboxd_match_reader, miauboxd_miauyomi_progress_writer, miauboxd_miauyomi_projection_reader;
create policy monitor_gate_read on miauboxd_private.miauyomi_generation_gate
 for select to miauboxd_match_reader, miauboxd_miauyomi_progress_writer, miauboxd_miauyomi_projection_reader
 using (true);
create or replace function miauboxd_private.miauyomi_edition_generation(owner_id uuid,target_id text)
returns text language sql stable security invoker set search_path = '' as $fn$
 select g.generation::text from miauboxd_private.miauyomi_work_generation g
 where g.user_id=owner_id and g.record_id=target_id and g.edition_signature is not null
   and exists (select 1 from miauboxd_private.miauyomi_generation_gate d where d.singleton and d.enabled)
$fn$;
commit;
