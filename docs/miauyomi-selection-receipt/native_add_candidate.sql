-- Native add candidate. Apply only in disposable PG17 after writer/history.
-- No hosted deployment until exact preflight + integration proofs. Gate OFF.
begin;
set local createrole_self_grant = 'set,inherit';
set local lock_timeout = '5s';
create role miauboxd_native_add_writer nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema miauboxd_private,miau_oauth_private to miauboxd_native_add_writer;
grant execute on function miauboxd_private.monitor_uid(),miauboxd_private.monitor_jwt(),
 miau_oauth_private.app_allowed(text),miauboxd_private.lock_miauyomi_progress(text,text),
 miauboxd_private.miauyomi_progress_target(uuid,text),
 miauboxd_private.miauyomi_saved_generation(uuid,text),
 miauboxd_private.miauyomi_edition_generation(uuid,text),
 miauboxd_private.miauyomi_require_active_link(uuid,uuid)
 to miauboxd_native_add_writer;

-- Public schema solely for the existing server-only Edge PostgREST helper.
create table public.miauyomi_verified_manga_cache (
 provider text not null check(provider in ('anilist','mal','kitsu')),
 catalog_id text not null check(catalog_id ~ '^[1-9][0-9]{0,9}$'),
 metadata jsonb not null check(jsonb_typeof(metadata)='object' and octet_length(metadata::text)<=16384),
 expires_at timestamptz not null,
 primary key(provider,catalog_id)
);
alter table public.miauyomi_verified_manga_cache enable row level security;
revoke all on public.miauyomi_verified_manga_cache from public,anon,authenticated,service_role;
grant select,insert,update,delete on public.miauyomi_verified_manga_cache to service_role;
grant select on public.miauyomi_verified_manga_cache to miauboxd_native_add_writer;
create policy native_read_verified on public.miauyomi_verified_manga_cache for select to miauboxd_native_add_writer
 using (expires_at>statement_timestamp() and expires_at<=statement_timestamp()+ interval '15 minutes');

create table miauboxd_private.miauyomi_native_gate (
 singleton boolean primary key check(singleton), enabled boolean not null default false
);
insert into miauboxd_private.miauyomi_native_gate(singleton) values(true);
alter table miauboxd_private.miauyomi_native_gate enable row level security;
revoke all on miauboxd_private.miauyomi_native_gate from public,anon,authenticated,service_role;
grant select on miauboxd_private.miauyomi_native_gate,miauboxd_private.miauyomi_generation_gate to miauboxd_native_add_writer;
create policy native_gate_read on miauboxd_private.miauyomi_native_gate for select to miauboxd_native_add_writer using(true);
create policy native_existing_gate_read on miauboxd_private.miauyomi_generation_gate for select to miauboxd_native_add_writer using(true);

-- RLS request role owns no table; require owner on every access.
grant select,insert,update (payload) on public.miau_backups to miauboxd_native_add_writer;
create policy native_parent_own on public.miau_backups for all to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid()) and app_id='miauboxd')
 with check(user_id=(select miauboxd_private.monitor_uid()) and app_id='miauboxd');
grant select,insert,update(entries) on miauboxd_private.backup_books to miauboxd_native_add_writer;
create policy native_books_own on miauboxd_private.backup_books for all to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid()) and app_id='miauboxd')
 with check(user_id=(select miauboxd_private.monitor_uid()) and app_id='miauboxd');
grant select on miauboxd_private.miauyomi_work_generation to miauboxd_native_add_writer;
create policy native_generation_own on miauboxd_private.miauyomi_work_generation for select to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid()));
grant select,insert,update(enabled) on miauboxd_private.miauyomi_match_consent,
 miauboxd_private.miauyomi_progress_consent to miauboxd_native_add_writer;
create policy native_match_own on miauboxd_private.miauyomi_match_consent for all to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid())) with check(user_id=(select miauboxd_private.monitor_uid()));
create policy native_progress_own on miauboxd_private.miauyomi_progress_consent for all to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid())) with check(user_id=(select miauboxd_private.monitor_uid()));
grant select,insert,update on miauboxd_private.miauyomi_work_consent to miauboxd_native_add_writer;
create policy native_work_consent_own on miauboxd_private.miauyomi_work_consent for all to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid())) with check(user_id=(select miauboxd_private.monitor_uid()));
grant select,insert on miauboxd_private.miauyomi_work_links to miauboxd_native_add_writer;
create policy native_link_own on miauboxd_private.miauyomi_work_links for all to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid())) with check(user_id=(select miauboxd_private.monitor_uid()));
grant select,insert,update on miauboxd_private.miauyomi_match_quota to miauboxd_native_add_writer;
create policy native_match_quota_own on miauboxd_private.miauyomi_match_quota for all to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid())) with check(user_id=(select miauboxd_private.monitor_uid()));

-- One request can have several opaque choices; consumed request is permanent
-- until account deletion. Store no receipt plaintext. Expired unconsumed
-- receipts are removed by next prepare; consumed keep their chosen link.
create table miauboxd_private.miauyomi_native_receipts (
 receipt_hash bytea primary key,
 user_id uuid not null references auth.users(id) on delete cascade,
 request_id uuid not null, work_key text not null,
 client_id text not null, session_id text not null,
 selection jsonb not null, entry jsonb not null, existing boolean not null,
 snapshot_revision bigint, saved_generation text, edition_hash bytea,
 match_state jsonb, progress_state jsonb, work_state jsonb,
 enable_account boolean not null, confirm_distinct boolean not null, verified_digest bytea, expires_at timestamptz not null,
 link_id uuid
);
create index native_receipt_owner_request on miauboxd_private.miauyomi_native_receipts(user_id, request_id);
create unique index native_request_consumed on miauboxd_private.miauyomi_native_receipts(user_id,request_id) where link_id is not null;
alter table miauboxd_private.miauyomi_native_receipts enable row level security;
revoke all on miauboxd_private.miauyomi_native_receipts from public,anon,authenticated,service_role;
grant select,insert,delete,update(link_id,selection,entry) on miauboxd_private.miauyomi_native_receipts to miauboxd_native_add_writer;
create policy native_receipt_own on miauboxd_private.miauyomi_native_receipts for all to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid())) with check(user_id=(select miauboxd_private.monitor_uid()));

-- Protect new native rows from old client omissions, including restores.
create table miauboxd_private.miauyomi_native_protection (
 user_id uuid not null references auth.users(id) on delete cascade,
 record_id text not null, incarnation_id text not null,
 request_id uuid not null, created_revision bigint not null,
 retired_at timestamptz, retirement_reason text,
 lineage_epoch bigint not null default 1 check(lineage_epoch>0),
 check((retired_at is null and retirement_reason is null) or
       (retired_at is not null and retirement_reason in ('work_removed','backup_deleted'))),
 primary key(user_id,record_id),
 unique(user_id,request_id)
);
alter table miauboxd_private.miauyomi_native_protection enable row level security;
revoke all on miauboxd_private.miauyomi_native_protection from public,anon,authenticated,service_role;
grant select,insert on miauboxd_private.miauyomi_native_protection to miauboxd_native_add_writer;
create policy native_protection_own on miauboxd_private.miauyomi_native_protection for all to miauboxd_native_add_writer
 using(user_id=(select miauboxd_private.monitor_uid())) with check(user_id=(select miauboxd_private.monitor_uid()));

-- A local incarnation may be retained across explicit cloud-only deletion.
-- Archive the old protection lineage; owner adoption can never erase it.
create table miauboxd_private.miauyomi_native_retirements (
 user_id uuid not null references auth.users(id) on delete cascade,
 record_id text not null, incarnation_id text not null,
 lineage_epoch bigint not null, generation_at_retirement bigint not null,
 retired_at timestamptz not null, reason text not null check(reason in ('work_removed','backup_deleted')),
 primary key(user_id,record_id,lineage_epoch)
);
alter table miauboxd_private.miauyomi_native_retirements enable row level security;
revoke all on miauboxd_private.miauyomi_native_retirements from public,anon,authenticated,service_role;

-- Pure helpers, private and granted only to new request role.
create function miauboxd_private.native_text_ok(v jsonb, maxlen integer, allow_empty boolean)
returns boolean language sql immutable set search_path='' as $fn$
 select coalesce(jsonb_typeof(v)='string' and char_length(v#>>'{}')<=maxlen
   and (allow_empty or char_length(btrim(v#>>'{}'))>0)
   and (v#>>'{}') !~ '[[:cntrl:]<>]'
   and not exists (select 1 from unnest(array[1564,8206,8207,8234,8235,8236,8237,8238,8294,8295,8296,8297]) n where strpos(v#>>'{}',chr(n))>0),false)
$fn$;
create function miauboxd_private.native_norm(v text)
returns text language sql immutable set search_path='' as $fn$
 select lower(btrim(regexp_replace(translate(coalesce(v,''),'‘’ʼ',repeat(chr(39),3)),'[[:space:]]+',' ','g')))
$fn$;
create function miauboxd_private.native_edition(v jsonb)
returns text language sql immutable set search_path='' as $fn$
 select concat_ws(' · ',nullif(v->>'bookPublisher',''),nullif(v->>'bookLanguage',''),nullif(v->>'releaseYear',''))
$fn$;
create function miauboxd_private.native_assert_gate()
returns void language plpgsql stable security invoker set search_path='' as $fn$
begin
 if not exists(select 1 from miauboxd_private.miauyomi_native_gate where singleton and enabled)
   or not exists(select 1 from miauboxd_private.miauyomi_generation_gate d where d.singleton and d.enabled
      and coalesce((to_jsonb(d)->>'rollout_enabled')::boolean, not (to_jsonb(d)?'pilot_owner')))
 then raise sqlstate 'PT409' using message='Native monitor disabled'; end if;
 if miauboxd_private.monitor_jwt()->>'session_id' is null then raise insufficient_privilege; end if;
end
$fn$;
create function miauboxd_private.native_take_quota(owner_id uuid)
returns void language plpgsql volatile security invoker set search_path='' as $fn$
declare t timestamptz:=statement_timestamp();
begin
 insert into miauboxd_private.miauyomi_match_quota as q(user_id,minute_start,minute_count,day_start,day_count)
 values(owner_id,date_trunc('minute',t,'UTC'),1,date_trunc('day',t,'UTC'),1)
 on conflict(user_id) do update set
 minute_start=greatest(q.minute_start,excluded.minute_start),
 minute_count=case when excluded.minute_start>q.minute_start then 1 else q.minute_count+1 end,
 day_start=greatest(q.day_start,excluded.day_start),
 day_count=case when excluded.day_start>q.day_start then 1 else q.day_count+1 end
 where (excluded.minute_start>q.minute_start or q.minute_count<20)
 and (excluded.day_start>q.day_start or q.day_count<100);
 if not found then raise sqlstate 'PT429' using message='Monitor lookup quota reached'; end if;
end
$fn$;

-- Guards exact owner/route/session using proven existing OAuth bridge.
create function public.miauboxd_miauyomi_verify_catalog_v1()
returns boolean language plpgsql volatile security definer set search_path='' as $fn$
declare owner_id uuid:=miauboxd_private.lock_miauyomi_progress('miauyomi','miauboxd_miauyomi_verify_catalog_v1');
begin
 perform miauboxd_private.native_assert_gate();
 return true;
end
$fn$;

-- Canonical entry using actual library_codec.dart required fields. Native
-- ID prefix denotes internal record identity, never a public provider ID.
create function miauboxd_private.native_entry(meta jsonb, provider text, catalog_id text)
returns jsonb language plpgsql volatile security invoker set search_path='' as $fn$
declare src text:=''; credit text; ids jsonb:='[]'::jsonb; k text;
begin
 if jsonb_typeof(meta) is distinct from 'object'
    or not miauboxd_private.native_text_ok(meta->'title',160,false)
    or not miauboxd_private.native_text_ok(coalesce(meta->'author','""'::jsonb),160,true)
    or not miauboxd_private.native_text_ok(coalesce(meta->'artist','""'::jsonb),160,true)
    or not miauboxd_private.native_text_ok(coalesce(meta->'synopsis','""'::jsonb),2400,true)
    or jsonb_typeof(coalesce(meta->'genres','[]'::jsonb)) is distinct from 'array'
 then raise invalid_parameter_value; end if;
 if jsonb_array_length(coalesce(meta->'genres','[]'::jsonb))>12 or exists(
  select 1 from jsonb_array_elements(coalesce(meta->'genres','[]'::jsonb)) g
  where not miauboxd_private.native_text_ok(g,60,false))
 then raise invalid_parameter_value; end if;
 credit:=concat_ws(' · ',nullif(btrim(meta->>'author'),''),nullif(btrim(meta->>'artist'),''));
 if char_length(credit)>323 then raise invalid_parameter_value; end if;
 if provider is not null then
  src:=case provider when 'anilist' then 'AniList' when 'mal' then 'Tenrai / MyAnimeList' when 'kitsu' then 'Kitsu' end;
  if src is null or catalog_id !~ '^[1-9][0-9]{0,9}$'
    or meta->>'provider' is distinct from provider or meta->>'id' is distinct from catalog_id
  then raise invalid_parameter_value; end if;
  ids:=jsonb_build_array(provider||':manga:'||catalog_id);
 end if;
 return jsonb_build_object(
 'id','miauyomi-native:'||gen_random_uuid(),'incarnation_id',gen_random_uuid(),'kind','book',
 'title',btrim(meta->>'title'),'synopsis',coalesce(meta->>'synopsis',''),'bookAuthor',credit,
 'genres',coalesce(meta->'genres','[]'::jsonb),'platforms',jsonb_build_array('Mangá'),
 'source',src,'externalIds',ids,'sourceUrl','','poster','','releaseYear','',
 'bookPublisher','','bookLanguage','','bookIsbn','','status','planned','progress',0,'total',0,
 'rating',0,'review','','history','[]'::jsonb);
end
$fn$;

-- Declarative prepare: no library/consent mutation. The only writes are
-- bounded lookup quota and opaque temporary receipt choices.
create function public.miauboxd_miauyomi_prepare_add_v1(
 p_work_key text,p_request_id uuid,p_selection jsonb,p_confirm_distinct boolean default false,
 p_enable_account_consent boolean default false
) returns jsonb language plpgsql volatile security definer set search_path='' as $fn$
declare
 owner_id uuid:=miauboxd_private.lock_miauyomi_progress('miauyomi','miauboxd_miauyomi_prepare_add_v1');
 mt jsonb; pt jsonb; wt jsonb; parent_revision bigint; docs jsonb; meta jsonb;
 v_provider text; v_catalog_id text; catalog_key text; qualifier text; choice jsonb;
 entry jsonb; target record; saved text; token text; count_exact integer:=0;
 result jsonb:='[]'::jsonb; matches jsonb[]:='{}'; selected jsonb; is_existing boolean; target_hash bytea; receipt_expires timestamptz;
begin
 perform miauboxd_private.native_assert_gate();
 if p_work_key is null or p_work_key !~ '^[0-9a-f]{64}$' or p_request_id is null
  or p_request_id::text !~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
  or p_confirm_distinct is null or p_enable_account_consent is null
  or jsonb_typeof(p_selection) is distinct from 'object' or octet_length(p_selection::text)>16384
 then raise invalid_parameter_value; end if;
 if p_selection?'edition_qualifier' then
  if not miauboxd_private.native_text_ok(p_selection->'edition_qualifier',80,false) then raise invalid_parameter_value; end if;
  qualifier:=miauboxd_private.native_norm(p_selection->>'edition_qualifier');
 end if;
 if p_selection->>'kind'='catalog' then
  -- Distinct creation is a deliberate custom-work action only. A direct
  -- caller cannot bypass catalog identity/homonym checks with this flag.
  if p_confirm_distinct then raise invalid_parameter_value using message='Distinct creation is custom-only'; end if;
  if exists(select 1 from jsonb_object_keys(p_selection) k where k not in ('kind','provider','id','edition_qualifier')) then raise invalid_parameter_value; end if;
  v_provider:=p_selection->>'provider'; v_catalog_id:=p_selection->>'id';
  if v_provider is null or v_provider not in ('anilist','mal','kitsu')
    or jsonb_typeof(p_selection->'id') is distinct from 'string' or v_catalog_id !~ '^[1-9][0-9]{0,9}$'
  then raise invalid_parameter_value; end if;
  select metadata into meta from public.miauyomi_verified_manga_cache c
   where c.provider=v_provider and c.catalog_id=v_catalog_id and c.expires_at>clock_timestamp()
    and c.expires_at<=clock_timestamp()+interval '15 minutes';
  if not found then return jsonb_build_object('state','unavailable','candidates','[]'::jsonb); end if;
  catalog_key:=v_provider||':manga:'||v_catalog_id;
 elsif p_selection->>'kind'='custom' then
  if exists(select 1 from jsonb_object_keys(p_selection) k where k not in ('kind','title','author','artist','synopsis','genres','edition_qualifier')) then raise invalid_parameter_value; end if;
  meta:=p_selection-'kind'-'edition_qualifier';
 else raise invalid_parameter_value; end if;
 -- Validate even if account consent is absent; no query of personal rows yet.
 entry:=miauboxd_private.native_entry(meta,v_provider,v_catalog_id);
 perform miauboxd_private.native_take_quota(owner_id);
 select jsonb_build_array(c.epoch,c.enabled) into mt from miauboxd_private.miauyomi_match_consent c where c.user_id=owner_id;
 select jsonb_build_array(c.epoch,c.enabled) into pt from miauboxd_private.miauyomi_progress_consent c where c.user_id=owner_id;
 if (mt->>'1' is distinct from 'true' or pt->>'1' is distinct from 'true')
    and not p_enable_account_consent then return jsonb_build_object('state','account_consent_required','candidates','[]'::jsonb); end if;
 if p_enable_account_consent and mt->>'1'='true' and pt->>'1'='true' then raise invalid_parameter_value; end if;
 if exists(select 1 from miauboxd_private.miauyomi_native_receipts r where r.user_id=owner_id and r.request_id=p_request_id and r.link_id is not null)
 then raise sqlstate 'PT409' using message='Monitor selection unavailable'; end if;
 delete from miauboxd_private.miauyomi_native_receipts r where r.user_id=owner_id and r.link_id is null
  and (r.expires_at<=clock_timestamp() or r.request_id=p_request_id);
 select b.revision into parent_revision from public.miau_backups b where b.user_id=owner_id and b.app_id='miauboxd';
 select b.entries into docs from miauboxd_private.backup_books b where b.user_id=owner_id and b.app_id='miauboxd';
 docs:=coalesce(docs,'[]'::jsonb);
 if jsonb_typeof(docs) is distinct from 'array' or jsonb_array_length(docs)>20000 or octet_length(docs::text)>11534336
 then raise sqlstate 'PT409' using message='Monitor snapshot unavailable'; end if;
 -- Exact chosen identity or exact title, never substring/private enumeration.
 select count(*) into count_exact from jsonb_array_elements(docs) x
 where catalog_key is not null and
  (x->'entry'->>'id'=catalog_key or coalesce(x->'entry'->'externalIds' ? catalog_key,false));
 select array(select x->'entry' from jsonb_array_elements(docs) x
  where x->'entry'->>'kind'='book' and x->'entry'->>'bookFanfic' is distinct from 'true'
    and (coalesce(x->'entry'->'platforms' ?| array['Mangá','Manhwa','Manhua','Webtoon','HQ','Quadrinhos'],false)
         or (catalog_key is not null and (x->'entry'->>'id'=catalog_key or coalesce(x->'entry'->'externalIds' ? catalog_key,false))))
    and ((catalog_key is not null and (x->'entry'->>'id'=catalog_key or coalesce(x->'entry'->'externalIds' ? catalog_key,false)))
      or (count_exact=0 and miauboxd_private.native_norm(x->'entry'->>'title')=miauboxd_private.native_norm(entry->>'title')))
    and (qualifier is null or miauboxd_private.native_norm(miauboxd_private.native_edition(x->'entry'))=qualifier)
  order by x->'entry'->>'id' limit 6) into matches;
 if cardinality(matches)>5 then return jsonb_build_object('state','unavailable','reason','refine_exact_edition','candidates','[]'::jsonb); end if;
 -- Never create duplicate exact catalog identity or bypass an excluded homonym.
 if catalog_key is not null and count_exact>0 and cardinality(matches)=0 then
   return jsonb_build_object('state','unavailable','reason','refine_exact_edition','candidates','[]'::jsonb);
 end if;
 if cardinality(matches)=0 and qualifier is not null then
   return jsonb_build_object('state','unavailable','reason','refine_exact_edition','candidates','[]'::jsonb);
 end if;
 if p_confirm_distinct and count_exact=0 and qualifier is null then matches:=array[entry];
 elsif cardinality(matches)=0 then matches:=array[entry]; end if;
 foreach selected in array matches loop
  if not miauboxd_private.native_text_ok(selected->'title',160,false) then
   return jsonb_build_object('state','unavailable','candidates','[]'::jsonb); end if;
  is_existing:=selected->>'id' is distinct from entry->>'id';
  saved:=null; wt:=null; target_hash:=null;
  if is_existing then
   select * into target from miauboxd_private.miauyomi_progress_target(owner_id,selected->>'id');
   if not found then return jsonb_build_object('state','unavailable','candidates','[]'::jsonb); end if;
   target_hash:=target.edition_hash;
   saved:=miauboxd_private.miauyomi_saved_generation(owner_id,selected->>'id');
   if saved is null then return jsonb_build_object('state','unavailable','candidates','[]'::jsonb); end if;
   select to_jsonb(w) into wt from miauboxd_private.miauyomi_work_consent w where w.user_id=owner_id and w.record_id=selected->>'id';
  end if;
  token:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
  receipt_expires:=clock_timestamp()+interval '5 minutes';
  insert into miauboxd_private.miauyomi_native_receipts(receipt_hash,user_id,request_id,work_key,client_id,session_id,
   selection,entry,existing,snapshot_revision,saved_generation,edition_hash,match_state,progress_state,work_state,
   enable_account,confirm_distinct,verified_digest,expires_at)
  values(sha256(convert_to(token,'UTF8')),owner_id,p_request_id,p_work_key,
   miauboxd_private.monitor_jwt()->>'client_id',miauboxd_private.monitor_jwt()->>'session_id',
   p_selection,case when is_existing then jsonb_build_object('id',selected->>'id','title',selected->>'title') else selected end,
   is_existing,parent_revision,saved,target_hash,mt,pt,wt,
   p_enable_account_consent,p_confirm_distinct,case when v_provider is not null then sha256(convert_to(meta::text,'UTF8')) end,receipt_expires);
  choice:=jsonb_build_object('receipt',token,'title',selected->>'title','existing',is_existing,
    'expires_at',receipt_expires);
  if miauboxd_private.native_text_ok(selected->'bookAuthor',160,false) then choice:=choice||jsonb_build_object('author',selected->>'bookAuthor'); end if;
  if char_length(miauboxd_private.native_edition(selected)) between 1 and 80
   and miauboxd_private.native_text_ok(to_jsonb(miauboxd_private.native_edition(selected)),80,false)
   then choice:=choice||jsonb_build_object('edition',miauboxd_private.native_edition(selected)); end if;
  result:=result||jsonb_build_array(choice);
 end loop;
 return jsonb_build_object('state',case when jsonb_array_length(result)=1 then 'ready' else 'needs_choice' end,'candidates',result);
end
$fn$;
-- Validate exact v60 shape and order. Called within lock before native write
-- and by deferred checks following both parent/sidecar writes.
create function miauboxd_private.native_assert_snapshot(parent_payload jsonb, docs jsonb)
returns void language plpgsql immutable set search_path='' as $fn$
declare legacy jsonb; n integer; total integer; row_item record; prev integer:=-1; ids integer; unique_ids integer;
begin
 legacy:=parent_payload#>'{library,entries}';
 if jsonb_typeof(parent_payload) is distinct from 'object'
  or parent_payload#>>'{library,format}' is distinct from 'miauboxd-library'
  or parent_payload#>>'{library,version}' is distinct from '1'
  or jsonb_typeof(parent_payload->'preferences') is distinct from 'object'
  or jsonb_typeof(legacy) is distinct from 'array' or jsonb_typeof(docs) is distinct from 'array'
 then raise sqlstate 'PT409' using message='Monitor snapshot unavailable'; end if;
 total:=jsonb_array_length(legacy)+jsonb_array_length(docs);
 if total>20000 or octet_length(parent_payload::text)+octet_length(docs::text)>10485760
 then raise sqlstate 'PT409' using message='Monitor snapshot unavailable'; end if;
 if exists(select 1 from jsonb_array_elements(legacy) x where jsonb_typeof(x) is distinct from 'object'
  or x->>'kind'='book' or jsonb_typeof(x->'id') is distinct from 'string')
 then raise sqlstate 'PT409' using message='Monitor snapshot unavailable'; end if;
 for row_item in select x.value as v,x.ordinality from jsonb_array_elements(docs) with ordinality x loop
  if jsonb_typeof(row_item.v->'entry') is distinct from 'object'
   or row_item.v->'entry'->>'kind' is distinct from 'book'
   or jsonb_typeof(row_item.v->'entry'->'id') is distinct from 'string'
   or jsonb_typeof(row_item.v->'position') is distinct from 'number'
   or row_item.v->>'position' !~ '^[0-9]{1,5}$'
  then raise sqlstate 'PT409' using message='Monitor snapshot unavailable'; end if;
  n:=(row_item.v->>'position')::integer;
  if n<=prev or n>=total or n>jsonb_array_length(legacy)+row_item.ordinality-1
  then raise sqlstate 'PT409' using message='Monitor snapshot unavailable'; end if;
  prev:=n;
 end loop;
 select count(*),count(distinct id) into ids,unique_ids from
 (select x->>'id' as id from jsonb_array_elements(legacy) x union all
  select x->'entry'->>'id' from jsonb_array_elements(docs) x) q;
 if ids<>unique_ids then raise sqlstate 'PT409' using message='Monitor snapshot unavailable'; end if;
end
$fn$;

create function public.miauboxd_miauyomi_commit_add_v1(
 p_request_id uuid,p_work_key text,p_receipt text,p_consent boolean,
 p_enable_account_consent boolean default false
) returns jsonb language plpgsql volatile security definer set search_path='' as $fn$
declare
 owner_id uuid:=miauboxd_private.lock_miauyomi_progress('miauyomi','miauboxd_miauyomi_commit_add_v1');
 r record; target record; existing_link record; row_id text;
 current_revision bigint; parent_payload jsonb; docs jsonb; next_docs jsonb; next_revision bigint;
 mt jsonb; pt jsonb; wt jsonb; saved text; active_gen text; lookup_epoch bigint; chapter_epoch bigint;
 verified jsonb; catalog_key text; link_uuid uuid;
begin
 perform miauboxd_private.native_assert_gate();
 if p_request_id is null or p_work_key is null or p_work_key !~ '^[0-9a-f]{64}$'
  or p_receipt is null or p_receipt !~ '^[0-9a-f]{64}$'
  or p_consent is distinct from true or p_enable_account_consent is null
 then raise invalid_parameter_value; end if;
 select * into r from miauboxd_private.miauyomi_native_receipts t
 where t.user_id=owner_id and t.receipt_hash=sha256(convert_to(p_receipt,'UTF8'));
 if not found or r.request_id is distinct from p_request_id or r.work_key is distinct from p_work_key
  or r.client_id is distinct from miauboxd_private.monitor_jwt()->>'client_id'
  or r.session_id is distinct from miauboxd_private.monitor_jwt()->>'session_id'
  or r.enable_account is distinct from p_enable_account_consent
  or r.expires_at<=clock_timestamp()
 then raise sqlstate 'PT409' using message='Monitor selection unavailable'; end if;
 row_id:=r.entry->>'id';
 if r.link_id is not null then
   perform miauboxd_private.miauyomi_require_active_link(owner_id,r.link_id);
   select * into target from miauboxd_private.miauyomi_progress_target(owner_id,row_id);
   if not found then raise sqlstate 'PT409' using message='Monitor selection unavailable'; end if;
   return jsonb_build_object('state','linked','link_id',r.link_id,'record_id',row_id,'title',target.selection->>'title');
 end if;
 if exists(select 1 from miauboxd_private.miauyomi_native_receipts t where t.user_id=owner_id and t.request_id=p_request_id and t.link_id is not null)
 then raise sqlstate 'PT409' using message='Monitor selection unavailable'; end if;
 select jsonb_build_array(c.epoch,c.enabled) into mt from miauboxd_private.miauyomi_match_consent c where c.user_id=owner_id;
 select jsonb_build_array(c.epoch,c.enabled) into pt from miauboxd_private.miauyomi_progress_consent c where c.user_id=owner_id;
 if mt is distinct from r.match_state or pt is distinct from r.progress_state
  or ((mt->>'1' is distinct from 'true' or pt->>'1' is distinct from 'true') and not p_enable_account_consent)
 then raise sqlstate 'PT409' using message='Monitor consent changed'; end if;
 select b.revision,b.payload into current_revision,parent_payload from public.miau_backups b
  where b.user_id=owner_id and b.app_id='miauboxd' for update;
 if current_revision is distinct from r.snapshot_revision then raise sqlstate 'PT409' using message='Monitor snapshot changed'; end if;
 select b.entries into docs from miauboxd_private.backup_books b where b.user_id=owner_id and b.app_id='miauboxd';
 docs:=coalesce(docs,'[]'::jsonb);
 if r.selection->>'kind'='catalog' then
  select c.metadata into verified from public.miauyomi_verified_manga_cache c
   where c.provider=r.selection->>'provider' and c.catalog_id=r.selection->>'id' and c.expires_at>clock_timestamp()
   and c.expires_at<=clock_timestamp()+interval '15 minutes';
  if not found or sha256(convert_to(verified::text,'UTF8')) is distinct from r.verified_digest
  then raise sqlstate 'PT409' using message='Monitor selection unavailable'; end if;
  catalog_key:=(r.selection->>'provider')||':manga:'||(r.selection->>'id');
 end if;
 if r.existing then
  if current_revision is null then raise sqlstate 'PT409' using message='Monitor selection unavailable'; end if;
  perform miauboxd_private.native_assert_snapshot(parent_payload,docs);
  select * into target from miauboxd_private.miauyomi_progress_target(owner_id,row_id);
  if not found or target.edition_hash is distinct from r.edition_hash
   or miauboxd_private.miauyomi_saved_generation(owner_id,row_id) is distinct from r.saved_generation
  then raise sqlstate 'PT409' using message='Monitor selection unavailable'; end if;
  select to_jsonb(w) into wt from miauboxd_private.miauyomi_work_consent w where w.user_id=owner_id and w.record_id=row_id;
  if wt is distinct from r.work_state then raise sqlstate 'PT409' using message='Monitor consent changed'; end if;
 else
  if catalog_key is not null and exists(select 1 from jsonb_array_elements(docs) x
   where x->'entry'->>'id'=catalog_key or coalesce(x->'entry'->'externalIds' ? catalog_key,false))
  then raise sqlstate 'PT409' using message='Monitor selection unavailable'; end if;
  if exists(select 1 from jsonb_array_elements(docs) x where x->'entry'->>'id'=row_id)
  then raise sqlstate 'PT409' using message='Monitor selection unavailable'; end if;
  if current_revision is null then
   parent_payload:=jsonb_build_object('library',jsonb_build_object('format','miauboxd-library','version',1,
    'exportedAt',to_char(clock_timestamp() at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),'entries','[]'::jsonb),
    'preferences','{}'::jsonb);
  end if;
  perform miauboxd_private.native_assert_snapshot(parent_payload,docs);
  next_docs:=docs||jsonb_build_array(jsonb_build_object('position',
    jsonb_array_length(parent_payload#>'{library,entries}')+jsonb_array_length(docs),'entry',r.entry));
  perform miauboxd_private.native_assert_snapshot(parent_payload,next_docs);
  if current_revision is null then
   insert into public.miau_backups(user_id,app_id,payload) values(owner_id,'miauboxd',parent_payload)
    on conflict(user_id,app_id) do nothing returning revision into next_revision;
  else
   update public.miau_backups b set payload=parent_payload where b.user_id=owner_id and b.app_id='miauboxd'
    and b.revision=current_revision returning b.revision into next_revision;
  end if;
  if next_revision is null then raise sqlstate 'PT409' using message='Monitor snapshot changed'; end if;
  insert into miauboxd_private.backup_books(user_id,app_id,entries) values(owner_id,'miauboxd',next_docs)
   on conflict(user_id,app_id) do update set entries=excluded.entries;
  -- AFTER generation trigger must have run by now; fail closed otherwise.
  if miauboxd_private.miauyomi_saved_generation(owner_id,row_id) is null then
   raise sqlstate 'PT409' using message='Monitor edition generation unproven';
  end if;
  insert into miauboxd_private.miauyomi_native_protection(user_id,record_id,incarnation_id,request_id,created_revision)
   values(owner_id,row_id,r.entry->>'incarnation_id',p_request_id,next_revision);
 end if;
 saved:=miauboxd_private.miauyomi_saved_generation(owner_id,row_id);
 select * into target from miauboxd_private.miauyomi_progress_target(owner_id,row_id);
 if not found or saved is null then raise sqlstate 'PT409' using message='Monitor edition unavailable'; end if;
 if p_enable_account_consent then
  insert into miauboxd_private.miauyomi_match_consent as c(user_id,enabled) values(owner_id,true)
    on conflict(user_id) do update set enabled=true where not c.enabled;
  insert into miauboxd_private.miauyomi_progress_consent as c(user_id,enabled) values(owner_id,true)
    on conflict(user_id) do update set enabled=true where not c.enabled;
 end if;
 select c.epoch into lookup_epoch from miauboxd_private.miauyomi_match_consent c where c.user_id=owner_id and c.enabled;
 select c.epoch into chapter_epoch from miauboxd_private.miauyomi_progress_consent c where c.user_id=owner_id and c.enabled;
 if lookup_epoch is null or chapter_epoch is null then raise sqlstate 'PT409' using message='Monitor consent changed'; end if;
 -- A current grant is reused unchanged; disabled/stale grant gets new identity.
 insert into miauboxd_private.miauyomi_work_consent as c(user_id,record_id,generation,match_epoch,progress_epoch,enabled)
 values(owner_id,row_id,saved,lookup_epoch,chapter_epoch,true)
 on conflict(user_id,record_id) do update set generation=excluded.generation,
  match_epoch=excluded.match_epoch,progress_epoch=excluded.progress_epoch,enabled=true,
  consent_revision=excluded.consent_revision,grant_id=excluded.grant_id
 where not c.enabled or (c.generation,c.match_epoch,c.progress_epoch) is distinct from
  (excluded.generation,excluded.match_epoch,excluded.progress_epoch);
 active_gen:=miauboxd_private.miauyomi_edition_generation(owner_id,row_id);
 if active_gen is null then raise sqlstate 'PT409' using message='Monitor edition unavailable'; end if;
 -- A different active target for the same work may not be replaced silently.
 if (select count(*) from miauboxd_private.miauyomi_work_links l where l.user_id=owner_id and l.work_key=p_work_key and l.retired_at is null and l.generation=miauboxd_private.miauyomi_edition_generation(owner_id,l.record_id))>1 then
  raise sqlstate 'PT409' using message='Monitor link unavailable'; end if;
 select l.* into existing_link from miauboxd_private.miauyomi_work_links l
  where l.user_id=owner_id and l.work_key=p_work_key and l.retired_at is null
    and l.generation=miauboxd_private.miauyomi_edition_generation(owner_id,l.record_id)
  limit 2;
 if found then
  if existing_link.record_id<>row_id or existing_link.edition_hash is distinct from target.edition_hash
    or existing_link.generation<>active_gen then raise sqlstate 'PT409' using message='Monitor link unavailable'; end if;
  link_uuid:=existing_link.link_id;
 else
  insert into miauboxd_private.miauyomi_work_links(user_id,work_key,record_id,edition_hash,generation,match_epoch,progress_epoch)
   values(owner_id,p_work_key,row_id,target.edition_hash,active_gen,lookup_epoch,chapter_epoch) returning link_id into link_uuid;
 end if;
 perform miauboxd_private.miauyomi_require_active_link(owner_id,link_uuid);
 update miauboxd_private.miauyomi_native_receipts t set link_id=link_uuid, selection='{}'::jsonb, entry=jsonb_build_object('id',row_id) where t.receipt_hash=r.receipt_hash;
 return jsonb_build_object('state','linked','link_id',link_uuid,'record_id',row_id,'title',target.selection->>'title');
end
$fn$;

-- Preserve protected record identity across ALL writes. Deferred trigger
-- sees complete v60 parent + sidecar state, not the intermediate split.
-- Security-definer trigger is owned by the migration owner (table owner).
create function miauboxd_private.native_protection_assert()
returns trigger language plpgsql volatile security definer set search_path='' as $fn$
declare owner_id uuid; parent_payload jsonb; docs jsonb;
begin
 if tg_op='DELETE' then
  if old.app_id is distinct from 'miauboxd' then return null; end if;
  owner_id:=old.user_id;
 else
  if new.app_id is distinct from 'miauboxd' then return null; end if;
  owner_id:=new.user_id;
 end if;
 select b.payload into parent_payload from public.miau_backups b where b.user_id=owner_id and b.app_id='miauboxd';
 select b.entries into docs from miauboxd_private.backup_books b where b.user_id=owner_id and b.app_id='miauboxd';
 docs:=coalesce(docs,'[]'::jsonb);
 -- Reserved native IDs must match an active owner lineage, including when
 -- another account imports an old backup or rewrites its record kind.
 if exists(select 1 from jsonb_array_elements(docs) x where x->'entry'->>'id' like 'miauyomi-native:%'
  and not exists(select 1 from miauboxd_private.miauyomi_native_protection p where p.user_id=owner_id
   and p.record_id=x->'entry'->>'id' and p.incarnation_id=x->'entry'->>'incarnation_id' and p.retired_at is null))
 or exists(select 1 from jsonb_array_elements(coalesce(parent_payload#>'{library,entries}','[]'::jsonb)) x
    where x->>'id' like 'miauyomi-native:%')
 then raise sqlstate 'PT409' using message='Protected adoption unavailable'; end if;
 if not exists(select 1 from miauboxd_private.miauyomi_native_protection p where p.user_id=owner_id)
 then return null; end if;
 if exists(select 1 from miauboxd_private.miauyomi_native_protection p
  where p.user_id=owner_id and ((p.retired_at is null and (
   select count(*) from jsonb_array_elements(docs) x where x->'entry'->>'id'=p.record_id
    and x->'entry'->>'incarnation_id'=p.incarnation_id)<>1)
   or (p.retired_at is not null and (exists(select 1 from jsonb_array_elements(docs) x where x->'entry'->>'id'=p.record_id)
    or exists(select 1 from jsonb_array_elements(coalesce(parent_payload#>'{library,entries}','[]'::jsonb)) x where x->>'id'=p.record_id)))))
 then raise sqlstate 'PT409' using message='Protected Miauyomi additions require explicit removal'; end if;
 if parent_payload is not null then perform miauboxd_private.native_assert_snapshot(parent_payload,docs); end if;
 return null;
end
$fn$;

-- Do not allow direct miau_backups PATCH/POST/upsert/delete to change
-- underlying legacy counts/positions or remove a protected parent.
-- Parent may only be changed by proper split writer/native RPC after ledger exists.
create function miauboxd_private.native_parent_guard()
returns trigger language plpgsql volatile security definer set search_path='' as $fn$
declare owner_id uuid; old_app text; new_app text;
begin
 if tg_op<>'INSERT' then old_app:=old.app_id; end if;
 if tg_op<>'DELETE' then new_app:=new.app_id; end if;
 if old_app is distinct from 'miauboxd' and new_app is distinct from 'miauboxd' then
  if tg_op='DELETE' then return old; else return new; end if;
 end if;
 owner_id:=case when tg_op='INSERT' then new.user_id else old.user_id end;
 perform pg_advisory_xact_lock(hashtextextended(owner_id::text,2587396104));
 if tg_op='UPDATE' and (old.user_id,old.app_id) is distinct from (new.user_id,new.app_id) then raise insufficient_privilege; end if;
 if exists(select 1 from miauboxd_private.miauyomi_native_protection p where p.user_id=owner_id and p.retired_at is null)
  and coalesce(current_setting('request.path',true),'') not in
   ('/rpc/miauboxd_books_backup_upload','/rpc/miauboxd_books_backup_upload_v61','/rpc/miauboxd_books_backup_upload_v62','/rpc/miauboxd_books_backup_delete_v61','/rpc/miauboxd_miauyomi_commit_add_v1')
  and (coalesce(current_setting('request.path',true),'')<>'' or current_setting('role',true)='authenticated')
 then raise sqlstate 'PT409' using message='Protected Miauyomi additions require versioned writer'; end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end
$fn$;
create trigger native_protected_parent_guard before insert or update or delete on public.miau_backups
 for each row execute function miauboxd_private.native_parent_guard();
create constraint trigger native_protected_parent_after after insert or update or delete on public.miau_backups
 deferrable initially deferred for each row execute function miauboxd_private.native_protection_assert();
create constraint trigger native_protected_sidecar_after after insert or update or delete on miauboxd_private.backup_books
 deferrable initially deferred for each row execute function miauboxd_private.native_protection_assert();
create function miauboxd_private.native_no_truncate_parent()
returns trigger language plpgsql security definer set search_path='' as $fn$
begin
 if exists(select 1 from miauboxd_private.miauyomi_native_protection where retired_at is null)
 then raise insufficient_privilege; end if;
 return null;
end
$fn$;
create trigger native_no_truncate_parent before truncate on public.miau_backups
 for each statement execute function miauboxd_private.native_no_truncate_parent();

-- Public functions only exact authenticating entry points. Private helpers
-- cannot be called by public roles.
revoke all on function miauboxd_private.native_text_ok(jsonb,integer,boolean),
 miauboxd_private.native_norm(text),miauboxd_private.native_edition(jsonb),
 miauboxd_private.native_assert_gate(),miauboxd_private.native_take_quota(uuid),
 miauboxd_private.native_entry(jsonb,text,text),miauboxd_private.native_assert_snapshot(jsonb,jsonb),
 miauboxd_private.native_protection_assert(),miauboxd_private.native_parent_guard(),miauboxd_private.native_no_truncate_parent()
 from public,anon,authenticated,service_role;
grant execute on function miauboxd_private.native_text_ok(jsonb,integer,boolean),
 miauboxd_private.native_norm(text),miauboxd_private.native_edition(jsonb),
 miauboxd_private.native_assert_gate(),miauboxd_private.native_take_quota(uuid),
 miauboxd_private.native_entry(jsonb,text,text),miauboxd_private.native_assert_snapshot(jsonb,jsonb)
 to miauboxd_native_add_writer;
grant usage,create on schema public to miauboxd_native_add_writer;
alter function public.miauboxd_miauyomi_verify_catalog_v1() owner to miauboxd_native_add_writer;
alter function public.miauboxd_miauyomi_prepare_add_v1(text,uuid,jsonb,boolean,boolean) owner to miauboxd_native_add_writer;
alter function public.miauboxd_miauyomi_commit_add_v1(uuid,text,text,boolean,boolean) owner to miauboxd_native_add_writer;
revoke create on schema public from miauboxd_native_add_writer;
revoke all on function public.miauboxd_miauyomi_verify_catalog_v1(),
 public.miauboxd_miauyomi_prepare_add_v1(text,uuid,jsonb,boolean,boolean),
 public.miauboxd_miauyomi_commit_add_v1(uuid,text,text,boolean,boolean) from public,anon,service_role;
grant execute on function public.miauboxd_miauyomi_verify_catalog_v1(),
 public.miauboxd_miauyomi_prepare_add_v1(text,uuid,jsonb,boolean,boolean),
 public.miauboxd_miauyomi_commit_add_v1(uuid,text,text,boolean,boolean) to authenticated;
do $guard$
declare
 body text:=pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure);
 anchor constant text:='if auth.jwt()->>''client_id'' is null then return; end if;';
 routes constant text:=$routes$
 -- Lock before direct parent DML acquires a row lock, using the same owner fence.
 if route='/miau_backups' and current_setting('request.method',true) in ('POST','PATCH','PUT','DELETE')
   and auth.uid() is not null and miau_oauth_private.app_allowed('miauboxd') then
   perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,2587396104));
 end if;
 -- Native add: three exact routes only; never the Boxd writer or snapshot.
 if route in ('/rpc/miauboxd_miauyomi_verify_catalog_v1','/rpc/miauboxd_miauyomi_prepare_add_v1','/rpc/miauboxd_miauyomi_commit_add_v1') then
    if auth.uid() is not null and auth.jwt()->>'role'='authenticated'
       and auth.jwt()->>'client_id' is not null and auth.jwt()->>'session_id' is not null
       and current_setting('request.method',true)='POST' and miau_oauth_private.app_allowed('miauyomi') then return; end if;
    raise insufficient_privilege using message='Monitor permission denied';
 end if;
$routes$;
begin
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor) then raise exception 'Unexpected OAuth guard'; end if;
 execute replace(body,anchor,routes||anchor);
end
$guard$;
commit;
