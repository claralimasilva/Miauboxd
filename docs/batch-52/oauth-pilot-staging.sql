-- Batch 52.7: staging candidate; supersedes oauth-deny-baseline.sql.
-- Do NOT apply both. No client is registered or enabled by this file.
begin;
do $guard$
begin
  if exists (
    select 1 from pg_db_role_setting s
    join pg_roles r on s.setrole=r.oid
    cross join lateral unnest(s.setconfig) as cfg(value)
    where r.rolname='authenticator' and cfg.value like 'pgrst.db_pre_request=%'
  ) then
    raise exception 'Existing API pre-request hook must be reviewed';
  end if;
end
$guard$;

create schema miau_oauth_private;
revoke all on schema miau_oauth_private from public;
grant usage on schema miau_oauth_private to authenticated, anon, service_role;
create table miau_oauth_private.clients (
  client_id uuid primary key references auth.oauth_clients(id) on delete cascade,
  app_id text not null check (app_id = 'miauboxd'),
  enabled boolean not null default false
);
alter table miau_oauth_private.clients enable row level security;
revoke all on miau_oauth_private.clients from public, anon, authenticated;

-- The Auth service validates the JWT signature. Never accept app metadata,
-- a request parameter or a user-supplied client name as authorization.
-- Definer is narrowly scoped to read the private registry and Auth metadata.
create function miau_oauth_private.app_allowed(required_app text)
returns boolean language sql stable security definer set search_path = ''
as $fn$
  select case
    when (select auth.jwt()->>'client_id') is null then true
    else exists (
      select 1
      from miau_oauth_private.clients c
      join auth.sessions s on s.oauth_client_id = c.client_id
      join auth.oauth_consents g on g.client_id = c.client_id and g.user_id = s.user_id
      where c.enabled and c.app_id = required_app
        and c.client_id::text = (select auth.jwt()->>'client_id')
        and s.id::text = (select auth.jwt()->>'session_id')
        and s.user_id = (select auth.uid())
        and (s.not_after is null or s.not_after > now())
        and g.revoked_at is null
    )
  end
$fn$;
revoke all on function miau_oauth_private.app_allowed(text) from public;
grant execute on function miau_oauth_private.app_allowed(text) to authenticated;

-- Exact route allowlist: unknown/new endpoints and Gymiau RPC are denied.
-- RLS still enforces ownership and privacy for permitted tables.
create function miau_oauth_private.pre_request()
returns void language plpgsql security invoker set search_path = ''
as $fn$
declare
  route text := current_setting('request.path', true);
begin
  if auth.jwt()->>'client_id' is null then return; end if;
  if not miau_oauth_private.app_allowed('miauboxd') or
      coalesce(route, '') not in (
        '/miau_backups',
        '/miauboxd_credential_backups',
        '/miauboxd_social_activity',
        '/miauboxd_social_activity_likes',
        '/miauboxd_social_activity_replies',
        '/miauboxd_social_blocks',
        '/miauboxd_social_follows',
        '/miauboxd_social_hidden_works',
        '/miauboxd_social_notifications',
        '/miauboxd_social_profiles',
        '/miauboxd_social_progress',
        '/miauboxd_social_replies',
        '/miauboxd_social_reports',
        '/miauboxd_social_review_likes',
        '/miauboxd_social_reviews',
        '/miauboxd_social_works',
        '/rpc/miau_backup_revision',
        '/rpc/miauboxd_social_activity_reactions',
        '/rpc/miauboxd_social_counts',
        '/rpc/miauboxd_social_library_summary',
        '/rpc/miauboxd_social_mark_notices_read',
        '/rpc/miauboxd_social_report',
        '/rpc/miauboxd_social_resolve_mention',
        '/rpc/miauboxd_social_review_reactions',
        '/rpc/miauboxd_social_review_summary',
        '/rpc/miauboxd_social_revision',
        '/rpc/miauboxd_social_send_activity_reply',
        '/rpc/miauboxd_social_send_review_reply',
        '/rpc/miauboxd_social_set_activity_like',
        '/rpc/miauboxd_social_set_review_like',
        '/rpc/miauboxd_social_sync_v5',
        '/rpc/miauboxd_social_withdraw_reviews'
      ) then
    raise insufficient_privilege using message = 'OAuth app access not allowed';
  end if;
end
$fn$;
revoke all on function miau_oauth_private.pre_request() from public;
grant execute on function miau_oauth_private.pre_request() to authenticated, anon, service_role;

-- Preserve all existing permissive/restrictive policies. The extra policy is
-- ANDed with the existing policies, including owner and moderation checks.
do $guard$
declare t record; predicate text;
begin
  for t in
    select n.nspname as schema_name, c.relname as table_name
    from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where c.relkind in ('r','p') and c.relrowsecurity
      and (n.nspname='public' or
        (n.nspname='storage' and c.relname in ('objects','buckets')))
  loop
    predicate := case
      when t.schema_name='public' and t.table_name in ('miau_backups','miauboxd_credential_backups')
        then 'miau_oauth_private.app_allowed(app_id)'
      when t.schema_name='public' and t.table_name in (
        'miauboxd_social_activity',
        'miauboxd_social_activity_likes','miauboxd_social_activity_replies',
        'miauboxd_social_blocks','miauboxd_social_follows',
        'miauboxd_social_hidden_works','miauboxd_social_notifications',
        'miauboxd_social_profiles','miauboxd_social_progress',
        'miauboxd_social_replies','miauboxd_social_reports',
        'miauboxd_social_review_likes','miauboxd_social_reviews','miauboxd_social_works')
        then '(select miau_oauth_private.app_allowed(''miauboxd''))'
      else '(select auth.jwt()->>''client_id'') is null'
    end;
    execute format(
      'create policy miau_oauth_pilot_guard on %I.%I as restrictive for all to authenticated using (%s) with check (%s)',
      t.schema_name,t.table_name,predicate,predicate);
  end loop;
end
$guard$;
alter role authenticator set pgrst.db_pre_request = 'miau_oauth_private.pre_request';
notify pgrst, 'reload config';
commit;

-- Register an actual public client only after staging validation and deployment
-- of Edge Function protections. No wildcard or fabricated production ID.
-- insert into miau_oauth_private.clients(client_id,app_id,enabled)
-- values ('<registered client UUID>', 'miauboxd', false);
-- Enable only following an explicit production rollout review.
