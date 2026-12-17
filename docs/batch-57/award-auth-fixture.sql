-- Only for an empty disposable CI database. Uses the existing real OAuth guard.
create role authenticator nologin;
create role authenticated nologin;
create role anon nologin;
create role service_role nologin bypassrls;
create schema auth;
grant usage on schema auth to authenticated, anon, service_role;
create function auth.jwt() returns jsonb language sql stable as $$
 select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb
$$;
create function auth.uid() returns uuid language sql stable as $$
 select (auth.jwt()->>'sub')::uuid
$$;
create table auth.users(id uuid primary key);
create table auth.oauth_clients(id uuid primary key);
create table auth.sessions(id uuid primary key,user_id uuid,oauth_client_id uuid,not_after timestamptz);
create table auth.oauth_consents(client_id uuid,user_id uuid,revoked_at timestamptz);
insert into auth.users values
 ('00000000-0000-0000-0000-000000000001'),
 ('00000000-0000-0000-0000-000000000002');
