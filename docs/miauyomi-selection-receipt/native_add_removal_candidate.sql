-- Explicit removal receipt and v61 writer. Apply after native add candidate
-- ONLY in disposable proof; native add remains OFF by default.
begin;
grant execute on function miauboxd_private.lock_miauyomi_progress(text,text)
 to miauboxd_books_monitor_writer;
grant select,update(retired_at,retirement_reason,lineage_epoch,created_revision) on miauboxd_private.miauyomi_native_protection to miauboxd_books_monitor_writer;
create policy native_protected_writer_own on miauboxd_private.miauyomi_native_protection for all to miauboxd_books_monitor_writer
 using(user_id=(select miauboxd_private.monitor_uid())) with check(user_id=(select miauboxd_private.monitor_uid()));
grant delete on public.miau_backups to miauboxd_books_monitor_writer;
grant select on miauboxd_private.miauyomi_work_generation to miauboxd_books_monitor_writer;
create policy native_backup_writer_generation_own on miauboxd_private.miauyomi_work_generation
 for select to miauboxd_books_monitor_writer using(user_id=(select miauboxd_private.monitor_uid()));
grant select,insert on miauboxd_private.miauyomi_native_retirements to miauboxd_books_monitor_writer;
create policy native_retirement_writer_own on miauboxd_private.miauyomi_native_retirements
 for all to miauboxd_books_monitor_writer using(user_id=(select miauboxd_private.monitor_uid()))
 with check(user_id=(select miauboxd_private.monitor_uid()));

create table miauboxd_private.miauyomi_native_removal_receipt (
 receipt_hash bytea primary key, user_id uuid not null references auth.users(id) on delete cascade,
 client_id text not null, session_id text not null, expected_revision bigint not null,
 records jsonb not null, expires_at timestamptz not null, consumed boolean not null default false
);
alter table miauboxd_private.miauyomi_native_removal_receipt enable row level security;
revoke all on miauboxd_private.miauyomi_native_removal_receipt from public,anon,authenticated,service_role;
grant select,insert,delete,update(consumed) on miauboxd_private.miauyomi_native_removal_receipt to miauboxd_books_monitor_writer;
create policy native_removal_receipt_own on miauboxd_private.miauyomi_native_removal_receipt for all to miauboxd_books_monitor_writer
 using(user_id=(select miauboxd_private.monitor_uid())) with check(user_id=(select miauboxd_private.monitor_uid()));

create function public.miauboxd_books_prepare_native_removals_v1(
 p_expected_revision bigint, p_records jsonb
) returns text language plpgsql volatile security definer set search_path='' as $fn$
declare owner_id uuid:=miauboxd_private.lock_miauyomi_progress('miauboxd','miauboxd_books_prepare_native_removals_v1');
 revision_now bigint; token text; count_ids integer; enriched jsonb;
begin
 if miauboxd_private.monitor_jwt()->>'session_id' is null then raise insufficient_privilege; end if;
 if p_expected_revision is null or p_expected_revision<1 or jsonb_typeof(p_records) is distinct from 'array'
   or octet_length(p_records::text)>262144 then raise invalid_parameter_value; end if;
 if jsonb_array_length(p_records) not between 1 and 1000 then raise invalid_parameter_value; end if;
 if exists(select 1 from jsonb_array_elements(p_records) r where jsonb_typeof(r) is distinct from 'object'
   or jsonb_typeof(r->'record_id') is distinct from 'string' or r->>'record_id' !~ '^miauyomi-native:[0-9a-f-]{36}$'
   or jsonb_typeof(r->'incarnation_id') is distinct from 'string' or r->>'incarnation_id' !~ '^[0-9a-f-]{36}$')
 then raise invalid_parameter_value; end if;
 if exists(select 1 from jsonb_array_elements(p_records) r cross join lateral jsonb_object_keys(r) k
    where k not in ('record_id','incarnation_id')) then raise invalid_parameter_value; end if;
 select count(distinct r->>'record_id') into count_ids from jsonb_array_elements(p_records) r;
 if count_ids<>jsonb_array_length(p_records) then raise invalid_parameter_value; end if;
 select b.revision into revision_now from public.miau_backups b where b.user_id=owner_id and b.app_id='miauboxd';
 if revision_now is distinct from p_expected_revision then raise sqlstate 'PT409' using message='Backup changed'; end if;
 -- Capture the exact active cloud lineage, not only local incarnation and
 -- parent revision (a cloud-only deletion can reset parent revision to one).
 select coalesce(jsonb_agg(jsonb_build_object('record_id',p.record_id,
  'incarnation_id',p.incarnation_id,'lineage_epoch',p.lineage_epoch) order by p.record_id),'[]'::jsonb) into enriched
 from jsonb_array_elements(p_records) x join miauboxd_private.miauyomi_native_protection p
  on p.user_id=owner_id and p.record_id=x->>'record_id' and p.incarnation_id=x->>'incarnation_id'
  and p.retired_at is null;
 if jsonb_array_length(enriched)<>jsonb_array_length(p_records)
 then raise sqlstate 'PT409' using message='Protected removal unavailable'; end if;
 delete from miauboxd_private.miauyomi_native_removal_receipt t
  where t.user_id=owner_id and (t.expires_at<=clock_timestamp() or (not t.consumed and t.session_id=miauboxd_private.monitor_jwt()->>'session_id'));
 token:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
 insert into miauboxd_private.miauyomi_native_removal_receipt values(
  sha256(convert_to(token,'UTF8')),owner_id,miauboxd_private.monitor_jwt()->>'client_id',
  miauboxd_private.monitor_jwt()->>'session_id',p_expected_revision,enriched,clock_timestamp()+interval '5 minutes',false);
 return token;
end
$fn$;

-- Existing exact v60 writer remains the only snapshot writer. Its internal
-- guard now accepts the v61 wrapper path, which consumes explicit removals.
-- The wrapper and trigger still require same account lock and revision.
do $patch$
declare body text:=pg_get_functiondef('public.miauboxd_books_backup_upload(jsonb,bigint)'::regprocedure);
 anchor constant text:='current_setting(''request.path'', true) is distinct from ''/rpc/miauboxd_books_backup_upload''';
 replacement constant text:='coalesce(current_setting(''request.path'',true),'''') not in (''/rpc/miauboxd_books_backup_upload'',''/rpc/miauboxd_books_backup_upload_v61'',''/rpc/miauboxd_books_backup_upload_v62'')';
begin
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor) then raise exception 'Unexpected v60 writer guard'; end if;
 execute replace(body,anchor,replacement);
end
$patch$;

create function public.miauboxd_books_backup_upload_v61(
 snapshot jsonb,expected_revision bigint, p_removal_receipt text
) returns table(revision bigint) language plpgsql volatile security definer set search_path='' as $fn$
declare owner_id uuid:=miauboxd_private.lock_miauyomi_progress('miauboxd','miauboxd_books_backup_upload_v61');
 r record; current_revision bigint; next_revision bigint; expected_count integer; changed integer;
begin
 if miauboxd_private.monitor_jwt()->>'session_id' is null then raise insufficient_privilege; end if;
 if expected_revision is null or expected_revision<1 or p_removal_receipt is null
  or p_removal_receipt !~ '^[0-9a-f]{64}$'
  or jsonb_typeof(snapshot#>'{library,entries}') is distinct from 'array'
  or octet_length(snapshot::text)>10485760 then raise invalid_parameter_value; end if;
 select * into r from miauboxd_private.miauyomi_native_removal_receipt t
 where t.user_id=owner_id and t.receipt_hash=sha256(convert_to(p_removal_receipt,'UTF8'));
 if not found or r.consumed or r.expires_at<=clock_timestamp() or r.expected_revision<>expected_revision
  or r.client_id is distinct from miauboxd_private.monitor_jwt()->>'client_id'
  or r.session_id is distinct from miauboxd_private.monitor_jwt()->>'session_id'
 then raise sqlstate 'PT409' using message='Protected removal unavailable'; end if;
 select b.revision into current_revision from public.miau_backups b where b.user_id=owner_id and b.app_id='miauboxd' for update;
 if current_revision is distinct from expected_revision then raise sqlstate 'PT409' using message='Backup changed'; end if;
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
 select w.revision into next_revision from public.miauboxd_books_backup_upload(snapshot,expected_revision) w;
 if next_revision is null then raise sqlstate 'PT409' using message='Backup changed'; end if;
 update miauboxd_private.miauyomi_native_removal_receipt t set consumed=true where t.receipt_hash=r.receipt_hash;
 return query select next_revision;
end
$fn$;

-- For an explicit full cloud backup deletion, the existing confirmation UI
-- must call this versioned operation instead of direct DELETE. No action
-- happens without CAS and explicit true. Account deletion still cascades.
create function public.miauboxd_books_backup_delete_v61(p_expected_revision bigint,p_confirm boolean)
returns boolean language plpgsql volatile security definer set search_path='' as $fn$
declare owner_id uuid:=miauboxd_private.lock_miauyomi_progress('miauboxd','miauboxd_books_backup_delete_v61');
 current_revision bigint; expected_count integer; archived integer;
begin
 if miauboxd_private.monitor_jwt()->>'session_id' is null then raise insufficient_privilege; end if;
 if p_confirm is distinct from true or p_expected_revision is null or p_expected_revision<1 then raise invalid_parameter_value; end if;
 select b.revision into current_revision from public.miau_backups b where b.user_id=owner_id and b.app_id='miauboxd' for update;
 if current_revision is distinct from p_expected_revision then raise sqlstate 'PT409' using message='Backup changed'; end if;
 select count(*) into expected_count from miauboxd_private.miauyomi_native_protection where user_id=owner_id and retired_at is null;
 with retired as (
  update miauboxd_private.miauyomi_native_protection p set retired_at=clock_timestamp(),retirement_reason='backup_deleted'
   where p.user_id=owner_id and p.retired_at is null returning p.*
 ) insert into miauboxd_private.miauyomi_native_retirements
 select z.user_id,z.record_id,z.incarnation_id,z.lineage_epoch,g.generation,z.retired_at,z.retirement_reason
 from retired z join miauboxd_private.miauyomi_work_generation g
  on g.user_id=z.user_id and g.record_id=z.record_id;
 get diagnostics archived=row_count;
 if archived<>expected_count then raise sqlstate 'PT409' using message='Monitor edition generation unproven'; end if;
 delete from public.miau_backups b where b.user_id=owner_id and b.app_id='miauboxd' and b.revision=p_expected_revision;
 if not found then raise sqlstate 'PT409' using message='Backup changed'; end if;
 return true;
end
$fn$;

grant usage,create on schema public to miauboxd_books_monitor_writer;
alter function public.miauboxd_books_prepare_native_removals_v1(bigint,jsonb) owner to miauboxd_books_monitor_writer;
alter function public.miauboxd_books_backup_upload_v61(jsonb,bigint,text) owner to miauboxd_books_monitor_writer;
alter function public.miauboxd_books_backup_delete_v61(bigint,boolean) owner to miauboxd_books_monitor_writer;
revoke create on schema public from miauboxd_books_monitor_writer;
revoke all on function public.miauboxd_books_prepare_native_removals_v1(bigint,jsonb),
 public.miauboxd_books_backup_upload_v61(jsonb,bigint,text),
 public.miauboxd_books_backup_delete_v61(bigint,boolean) from public,anon,service_role;
grant execute on function public.miauboxd_books_prepare_native_removals_v1(bigint,jsonb),
 public.miauboxd_books_backup_upload_v61(jsonb,bigint,text),
 public.miauboxd_books_backup_delete_v61(bigint,boolean) to authenticated;
do $guard$
declare
 body text:=pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure);
 anchor constant text:='if auth.jwt()->>''client_id'' is null then return; end if;';
 routes constant text:=$routes$
 if route in ('/rpc/miauboxd_books_prepare_native_removals_v1','/rpc/miauboxd_books_backup_upload_v61','/rpc/miauboxd_books_backup_delete_v61') then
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
