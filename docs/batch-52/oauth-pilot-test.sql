\set ON_ERROR_STOP on
-- Run only against an empty disposable PostgreSQL instance as postgres.
create role authenticator;
create role authenticated;
create role anon;
create role service_role;
create schema auth;
grant usage on schema auth to authenticated, anon, service_role;
create function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb
$$;
create function auth.uid() returns uuid language sql stable as $$
  select (auth.jwt()->>'sub')::uuid
$$;
create table auth.oauth_clients(id uuid primary key);
create table auth.sessions(id uuid primary key, user_id uuid, oauth_client_id uuid, not_after timestamptz);
create table auth.oauth_consents(client_id uuid, user_id uuid, revoked_at timestamptz);
create table public.miau_backups(user_id uuid, app_id text, payload text);
alter table public.miau_backups enable row level security;
grant select,insert,update,delete on public.miau_backups to authenticated;
create policy owner_only on public.miau_backups for all to authenticated
  using (auth.uid()=user_id) with check (auth.uid()=user_id);
create table public.miauboxd_credential_backups(user_id uuid, app_id text, payload text);
alter table public.miauboxd_credential_backups enable row level security;
grant select on public.miauboxd_credential_backups to authenticated;
create policy credential_owner on public.miauboxd_credential_backups for select to authenticated using (auth.uid()=user_id);
create table public.miau_treino_web_push(user_id uuid);
alter table public.miau_treino_web_push enable row level security;
grant select on public.miau_treino_web_push to authenticated;
create policy push_owner on public.miau_treino_web_push for select to authenticated using (auth.uid()=user_id);
insert into auth.oauth_clients values ('00000000-0000-0000-0000-000000000011'),('00000000-0000-0000-0000-000000000012');
insert into auth.sessions values ('00000000-0000-0000-0000-000000000021','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000011',null);
insert into auth.oauth_consents values ('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000001',null);
insert into public.miau_backups values
 ('00000000-0000-0000-0000-000000000001','miauboxd','fixture'),
 ('00000000-0000-0000-0000-000000000001','miau-treino','fixture'),
 ('00000000-0000-0000-0000-000000000002','miauboxd','fixture');
insert into public.miauboxd_credential_backups values ('00000000-0000-0000-0000-000000000001','miauboxd','fixture'),('00000000-0000-0000-0000-000000000001','miau-treino','fixture'),('00000000-0000-0000-0000-000000000002','miauboxd','fixture');
insert into public.miau_treino_web_push values ('00000000-0000-0000-0000-000000000001');
\ir oauth-pilot-staging.sql
\ir ../batch-59/welcome-follow-suggestions-oauth.sql
\ir ../batch-59/welcome-follow-suggestions-oauth.sql
insert into miau_oauth_private.clients values ('00000000-0000-0000-0000-000000000011','miauboxd',false);
set role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001"}',false);
do $$begin
  if (select count(*) from public.miau_backups)<>2 then raise exception 'legacy regression'; end if;
  perform miau_oauth_private.pre_request();
end$$;
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001","client_id":"00000000-0000-0000-0000-000000000011","session_id":"00000000-0000-0000-0000-000000000021"}',false);
select set_config('request.path','/miau_backups',false);
do $$begin
  if exists(select 1 from public.miau_backups) then raise exception 'disabled client read'; end if;
  begin perform miau_oauth_private.pre_request(); raise exception 'disabled client route'; exception when insufficient_privilege then null; end;
end$$;
reset role;
update miau_oauth_private.clients set enabled=true;
set role authenticated;
do $$begin
  perform miau_oauth_private.pre_request();
  if (select count(*) from public.miau_backups)<>1 then raise exception 'backup isolation'; end if;
  if (select count(*) from public.miauboxd_credential_backups)<>1 then raise exception 'credential isolation'; end if;
  if exists(select 1 from public.miau_treino_web_push) then raise exception 'cross-app push'; end if;
  begin
    insert into public.miau_backups values ('00000000-0000-0000-0000-000000000001','miau-treino','fixture');
    raise exception 'cross-app insert';
  exception when insufficient_privilege then null; end;
  begin
    update public.miau_backups set app_id='miau-treino';
    raise exception 'cross-app update';
  exception when insufficient_privilege then null; end;
  perform set_config('request.path','/rpc/gymiau_action',false);
  begin perform miau_oauth_private.pre_request(); raise exception 'cross-app RPC'; exception when insufficient_privilege then null; end;
  perform set_config('request.path','/rpc/miauboxd_social_counts',false);
  perform miau_oauth_private.pre_request();
  perform set_config('request.path','/rpc/miauboxd_welcome_suggestions',false);
  perform miau_oauth_private.pre_request();
  perform set_config('request.path','/rpc/miauboxd_welcome_suggestions_unknown',false);
  begin perform miau_oauth_private.pre_request(); raise exception 'welcome route must match exactly'; exception when insufficient_privilege then null; end;
  perform set_config('request.path','/new_unreviewed_table',false);
  begin perform miau_oauth_private.pre_request(); raise exception 'unknown route'; exception when insufficient_privilege then null; end;
end$$;
reset role;
update auth.oauth_consents set revoked_at=now();
set role authenticated;
do $$begin
  if exists(select 1 from public.miau_backups) then raise exception 'revoked consent read'; end if;
  perform set_config('request.path','/miau_backups',false);
  begin perform miau_oauth_private.pre_request(); raise exception 'revoked consent route'; exception when insufficient_privilege then null; end;
  perform set_config('request.path','/rpc/miauboxd_welcome_suggestions',false);
  begin perform miau_oauth_private.pre_request(); raise exception 'revoked consent welcome route'; exception when insufficient_privilege then null; end;
end$$;
reset role;
update auth.oauth_consents set revoked_at=null;
delete from auth.sessions;
set role authenticated;
do $$begin
  if exists(select 1 from public.miau_backups) then raise exception 'deleted session read'; end if;
end$$;
reset role;
select 'PASS: synthetic legacy, client, app, route and revocation isolation' as result;
