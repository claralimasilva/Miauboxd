-- Explicit re-adoption after cloud-only backup deletion. Local record ID
-- and incarnation remain untouched (attachments/progress refer to them).
-- New cloud lineage + generation never resurrects an old monitor link.
-- Candidate only, disposable PG17; apply after native_add_removal_candidate.
begin;
create table miauboxd_private.miauyomi_native_adoption_receipt (
 receipt_hash bytea primary key,
 user_id uuid not null references auth.users(id) on delete cascade,
 client_id text not null, session_id text not null,
 expected_revision bigint, records jsonb not null,
 expires_at timestamptz not null, consumed boolean not null default false
);
alter table miauboxd_private.miauyomi_native_adoption_receipt enable row level security;
revoke all on miauboxd_private.miauyomi_native_adoption_receipt from public,anon,authenticated,service_role;
grant select,insert,delete,update(consumed) on miauboxd_private.miauyomi_native_adoption_receipt to miauboxd_books_monitor_writer;
create policy native_adopt_receipt_own on miauboxd_private.miauyomi_native_adoption_receipt
 for all to miauboxd_books_monitor_writer
 using(user_id=(select miauboxd_private.monitor_uid())) with check(user_id=(select miauboxd_private.monitor_uid()));

-- The user explicitly chooses to send/merge/restart the backup. A remote
-- record omitted due to individual removal is never adoptable. Old clients
-- cannot use these routes by accident. No new grant/link is created.
create function public.miauboxd_books_prepare_native_adoption_v1(
 p_expected_revision bigint,p_records jsonb,p_confirm boolean
) returns text language plpgsql volatile security definer set search_path='' as $fn$
declare owner_id uuid:=miauboxd_private.lock_miauyomi_progress('miauboxd','miauboxd_books_prepare_native_adoption_v1');
 revision_now bigint; token text; enriched jsonb;
begin
 if miauboxd_private.monitor_jwt()->>'session_id' is null then raise insufficient_privilege; end if;
 if p_confirm is distinct from true or (p_expected_revision is not null and p_expected_revision<1)
  or jsonb_typeof(p_records) is distinct from 'array' or octet_length(p_records::text)>262144
 then raise invalid_parameter_value; end if;
 if jsonb_array_length(p_records) not between 1 and 1000 then raise invalid_parameter_value; end if;
 if exists(select 1 from jsonb_array_elements(p_records) r where jsonb_typeof(r) is distinct from 'object'
  or jsonb_typeof(r->'record_id') is distinct from 'string' or r->>'record_id' !~ '^miauyomi-native:[0-9a-f-]{36}$'
  or jsonb_typeof(r->'incarnation_id') is distinct from 'string' or r->>'incarnation_id' !~ '^[0-9a-f-]{36}$')
 then raise invalid_parameter_value; end if;
 if exists(select 1 from jsonb_array_elements(p_records) r cross join lateral jsonb_object_keys(r) k
  where k not in ('record_id','incarnation_id')) then raise invalid_parameter_value; end if;
 if (select count(distinct r->>'record_id') from jsonb_array_elements(p_records) r)<>jsonb_array_length(p_records)
 then raise invalid_parameter_value; end if;
 select b.revision into revision_now from public.miau_backups b where b.user_id=owner_id and b.app_id='miauboxd';
 if revision_now is distinct from p_expected_revision then raise sqlstate 'PT409' using message='Backup changed'; end if;
 -- Match exact old ownership, known cloud-only retirement, current lineage
 -- and an incarnation generation tombstone. Any mismatch -> same error.
 select coalesce(jsonb_agg(jsonb_build_object('record_id',p.record_id,'incarnation_id',p.incarnation_id,
  'lineage_epoch',p.lineage_epoch,'tombstone_generation',g.generation) order by p.record_id),'[]'::jsonb)
 into enriched
 from jsonb_array_elements(p_records) x
 join miauboxd_private.miauyomi_native_protection p on p.user_id=owner_id and p.record_id=x->>'record_id'
  and p.incarnation_id=x->>'incarnation_id' and p.retired_at is not null and p.retirement_reason='backup_deleted'
 join miauboxd_private.miauyomi_native_retirements h on h.user_id=p.user_id and h.record_id=p.record_id
  and h.lineage_epoch=p.lineage_epoch and h.reason='backup_deleted' and h.incarnation_id=p.incarnation_id
 join miauboxd_private.miauyomi_work_generation g on g.user_id=p.user_id and g.record_id=p.record_id
  and g.edition_signature is null and g.generation>h.generation_at_retirement;
 if jsonb_array_length(enriched)<>jsonb_array_length(p_records)
 then raise sqlstate 'PT409' using message='Protected adoption unavailable'; end if;
 delete from miauboxd_private.miauyomi_native_adoption_receipt t where t.user_id=owner_id
  and (t.expires_at<=clock_timestamp() or (not t.consumed and t.session_id=miauboxd_private.monitor_jwt()->>'session_id'));
 token:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
 insert into miauboxd_private.miauyomi_native_adoption_receipt values(
  sha256(convert_to(token,'UTF8')),owner_id,miauboxd_private.monitor_jwt()->>'client_id',
  miauboxd_private.monitor_jwt()->>'session_id',p_expected_revision,enriched,clock_timestamp()+interval '5 minutes',false);
 return token;
end
$fn$;

create function public.miauboxd_books_backup_upload_v62(
 snapshot jsonb,expected_revision bigint,p_adoption_receipt text,p_removal_receipt text default null
) returns table(revision bigint) language plpgsql volatile security definer set search_path='' as $fn$
declare owner_id uuid:=miauboxd_private.lock_miauyomi_progress('miauboxd','miauboxd_books_backup_upload_v62');
 a record; r record; current_revision bigint; next_revision bigint; changed integer;
begin
 if miauboxd_private.monitor_jwt()->>'session_id' is null then raise insufficient_privilege; end if;
 if (expected_revision is not null and expected_revision<1) or p_adoption_receipt is null
  or p_adoption_receipt !~ '^[0-9a-f]{64}$'
  or jsonb_typeof(snapshot#>'{library,entries}') is distinct from 'array'
  or octet_length(snapshot::text)>10485760 then raise invalid_parameter_value; end if;
 select * into a from miauboxd_private.miauyomi_native_adoption_receipt t
 where t.user_id=owner_id and t.receipt_hash=sha256(convert_to(p_adoption_receipt,'UTF8'));
 if not found or a.consumed or a.expires_at<=clock_timestamp() or a.expected_revision is distinct from expected_revision
  or a.client_id is distinct from miauboxd_private.monitor_jwt()->>'client_id'
  or a.session_id is distinct from miauboxd_private.monitor_jwt()->>'session_id'
 then raise sqlstate 'PT409' using message='Protected adoption unavailable'; end if;
 select b.revision into current_revision from public.miau_backups b
  where b.user_id=owner_id and b.app_id='miauboxd' for update;
 if current_revision is distinct from expected_revision then raise sqlstate 'PT409' using message='Backup changed'; end if;
 if exists(select 1 from jsonb_array_elements(a.records) x
  where (select count(*) from jsonb_array_elements(snapshot#>'{library,entries}') e
     where e->>'id'=x->>'record_id' and e->>'incarnation_id'=x->>'incarnation_id'
       and e->>'kind'='book')<>1)
 then raise invalid_parameter_value; end if;
 -- An explicit merge can include independently confirmed removals as well.
 if p_removal_receipt is not null then
  if expected_revision is null or p_removal_receipt !~ '^[0-9a-f]{64}$' then raise invalid_parameter_value; end if;
  select * into r from miauboxd_private.miauyomi_native_removal_receipt t
   where t.user_id=owner_id and t.receipt_hash=sha256(convert_to(p_removal_receipt,'UTF8'));
  if not found or r.consumed or r.expires_at<=clock_timestamp() or r.expected_revision<>expected_revision
   or r.client_id is distinct from miauboxd_private.monitor_jwt()->>'client_id'
   or r.session_id is distinct from miauboxd_private.monitor_jwt()->>'session_id'
  then raise sqlstate 'PT409' using message='Protected removal unavailable'; end if;
  if exists(select 1 from jsonb_array_elements(r.records) x join jsonb_array_elements(snapshot#>'{library,entries}') e
   on e->>'id'=x->>'record_id') then raise invalid_parameter_value; end if;
  with retired as (
   update miauboxd_private.miauyomi_native_protection p set retired_at=clock_timestamp(),retirement_reason='work_removed'
    where p.user_id=owner_id and p.retired_at is null and exists(
      select 1 from jsonb_array_elements(r.records) x where x->>'record_id'=p.record_id and x->>'incarnation_id'=p.incarnation_id
      and (x->>'lineage_epoch')::bigint=p.lineage_epoch)
    returning p.*
  ) insert into miauboxd_private.miauyomi_native_retirements
   select z.user_id,z.record_id,z.incarnation_id,z.lineage_epoch,g.generation,z.retired_at,z.retirement_reason
   from retired z join miauboxd_private.miauyomi_work_generation g
    on g.user_id=z.user_id and g.record_id=z.record_id;
  get diagnostics changed=row_count;
  if changed<>jsonb_array_length(r.records) then raise sqlstate 'PT409' using message='Protected removal unavailable'; end if;
 end if;
 -- Explicitly re-adopt only the receipt's exact retired lineages. Do not
 -- edit local incarnation, metadata or history; the v60 snapshot remains
 -- the authoritative writer payload. The trigger proves a new cloud generation.
 update miauboxd_private.miauyomi_native_protection p
  set retired_at=null,retirement_reason=null,lineage_epoch=p.lineage_epoch+1
 where p.user_id=owner_id and p.retired_at is not null and p.retirement_reason='backup_deleted'
 and exists(select 1 from jsonb_array_elements(a.records) x
  join miauboxd_private.miauyomi_work_generation g on g.user_id=owner_id and g.record_id=x->>'record_id'
    and g.edition_signature is null and g.generation=(x->>'tombstone_generation')::bigint
  where x->>'record_id'=p.record_id and x->>'incarnation_id'=p.incarnation_id
   and (x->>'lineage_epoch')::bigint=p.lineage_epoch);
 get diagnostics changed=row_count;
 if changed<>jsonb_array_length(a.records) then raise sqlstate 'PT409' using message='Protected adoption unavailable'; end if;
 select w.revision into next_revision from public.miauboxd_books_backup_upload(snapshot,expected_revision) w;
 if next_revision is null then raise sqlstate 'PT409' using message='Backup changed'; end if;
 if exists(select 1 from jsonb_array_elements(a.records) x where not exists(
  select 1 from miauboxd_private.miauyomi_work_generation g where g.user_id=owner_id
   and g.record_id=x->>'record_id' and g.incarnation_id=x->>'incarnation_id'
   and g.generation>(x->>'tombstone_generation')::bigint and g.edition_signature is not null))
 then raise sqlstate 'PT409' using message='Monitor edition generation unproven'; end if;
 update miauboxd_private.miauyomi_native_protection p set created_revision=next_revision
 where p.user_id=owner_id and exists(select 1 from jsonb_array_elements(a.records) x where x->>'record_id'=p.record_id);
 update miauboxd_private.miauyomi_native_adoption_receipt t set consumed=true where t.receipt_hash=a.receipt_hash;
 if p_removal_receipt is not null then
  update miauboxd_private.miauyomi_native_removal_receipt t set consumed=true where t.receipt_hash=r.receipt_hash;
 end if;
 return query select next_revision;
end
$fn$;
-- Revision is a CAS inside a parent lifetime, not a permanent epoch:
-- deleting/recreating the backup can reset it to one. Invalidate every
-- unconsumed native/add/remove/adoption receipt at the actual DELETE, under
-- the existing BEFORE parent owner lock, including a permitted legacy
-- DELETE of a parent with no protected rows. Consumed add receipts retain
-- link history and can only replay while their link remains active.
create function miauboxd_private.native_invalidate_receipts_parent_delete()
returns trigger language plpgsql volatile security definer set search_path='' as $fn$
begin
 if old.app_id is distinct from 'miauboxd' then return null; end if;
 delete from miauboxd_private.miauyomi_native_receipts
  where user_id=old.user_id and link_id is null;
 delete from miauboxd_private.miauyomi_native_removal_receipt
  where user_id=old.user_id and not consumed;
 delete from miauboxd_private.miauyomi_native_adoption_receipt
  where user_id=old.user_id and not consumed;
 return null;
end
$fn$;
revoke all on function miauboxd_private.native_invalidate_receipts_parent_delete()
 from public,anon,authenticated,service_role;
create trigger native_invalidate_receipts_parent_delete after delete on public.miau_backups
 for each row execute function miauboxd_private.native_invalidate_receipts_parent_delete();
-- CAS cannot survive parent TRUNCATE either. The existing sidecar already
-- forbids TRUNCATE CASCADE; fail closed for outstanding receipts as well.
create or replace function miauboxd_private.native_no_truncate_parent()
returns trigger language plpgsql security definer set search_path='' as $fn$
begin
 if exists(select 1 from miauboxd_private.miauyomi_native_protection where retired_at is null)
  or exists(select 1 from miauboxd_private.miauyomi_native_receipts where link_id is null)
  or exists(select 1 from miauboxd_private.miauyomi_native_removal_receipt where not consumed)
  or exists(select 1 from miauboxd_private.miauyomi_native_adoption_receipt where not consumed)
 then raise insufficient_privilege; end if;
 return null;
end
$fn$;

grant usage,create on schema public to miauboxd_books_monitor_writer;
alter function public.miauboxd_books_prepare_native_adoption_v1(bigint,jsonb,boolean) owner to miauboxd_books_monitor_writer;
alter function public.miauboxd_books_backup_upload_v62(jsonb,bigint,text,text) owner to miauboxd_books_monitor_writer;
revoke create on schema public from miauboxd_books_monitor_writer;
revoke all on function public.miauboxd_books_prepare_native_adoption_v1(bigint,jsonb,boolean),
 public.miauboxd_books_backup_upload_v62(jsonb,bigint,text,text) from public,anon,service_role;
grant execute on function public.miauboxd_books_prepare_native_adoption_v1(bigint,jsonb,boolean),
 public.miauboxd_books_backup_upload_v62(jsonb,bigint,text,text) to authenticated;
do $guard$
declare
 body text:=pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure);
 anchor constant text:='if auth.jwt()->>''client_id'' is null then return; end if;';
 routes constant text:=$routes$
 if route in ('/rpc/miauboxd_books_prepare_native_adoption_v1','/rpc/miauboxd_books_backup_upload_v62') then
   if auth.uid() is not null and auth.jwt()->>'role'='authenticated'
      and auth.jwt()->>'client_id' is not null and auth.jwt()->>'session_id' is not null
      and current_setting('request.method',true)='POST' and miau_oauth_private.app_allowed('miauboxd') then return; end if;
   raise insufficient_privilege using message='Monitor permission denied';
 end if;
$routes$;
begin
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor) then raise exception 'Unexpected OAuth guard'; end if;
 execute replace(body,anchor,routes||anchor);
end
$guard$;
commit;
