-- Batch 52.2: staged baseline, NOT an automatically applied migration.
-- Run in a test project first. OAuth clients are intentionally denied until
-- each client's exact ID and permitted app resources are configured.
begin;
do $guard$
declare t record;
begin
  for t in
    select n.nspname as schema_name, c.relname as table_name
    from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where c.relkind in ('r','p') and c.relrowsecurity
      and (n.nspname='public' or
           (n.nspname='storage' and c.relname='objects'))
  loop
    execute format(
      'create policy miau_oauth_pending_guard on %I.%I as restrictive for all to authenticated using ((select auth.jwt()->>''client_id'') is null) with check ((select auth.jwt()->>''client_id'') is null)',
      t.schema_name,t.table_name);
  end loop;
end
$guard$;

-- PostgREST guard also covers RPCs whose security-definer internals can
-- bypass RLS. Do not install over an existing pre-request hook.
do $guard$
begin
  if exists (
    select 1 from pg_db_role_setting s join pg_roles r on s.setrole=r.oid,
    lateral unnest(s.setconfig) as cfg(value)
    where r.rolname='authenticator' and cfg.value like 'pgrst.db_pre_request=%'
  ) then
    raise exception 'Existing API pre-request hook must be reviewed';
  end if;
end
$guard$;
create schema if not exists miau_oauth_private;
revoke all on schema miau_oauth_private from public;
grant usage on schema miau_oauth_private to authenticated, anon, service_role;
create function miau_oauth_private.pre_request()
returns void language plpgsql security invoker set search_path = ''
as $fn$
begin
  if auth.jwt()->>'client_id' is not null then
    raise insufficient_privilege using message = 'OAuth app access not enabled';
  end if;
end
$fn$;
revoke all on function miau_oauth_private.pre_request() from public;
grant execute on function miau_oauth_private.pre_request() to authenticated, anon, service_role;
alter role authenticator set pgrst.db_pre_request = 'miau_oauth_private.pre_request';
notify pgrst, 'reload config';
commit;

-- This is only a deny-by-default baseline. Edge Functions, Realtime,
-- additional exposed schemas, and future tables need independent review.
-- Do NOT enable OAuth Server after this script alone.
