-- Standalone disposable PostgreSQL database only; models hosted table and
-- revision trigger. No project identifiers, secrets or live account data.
\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create role service_role;
create schema auth;
create table auth.users (id uuid primary key);
create function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb)
$$;
create function auth.uid() returns uuid language sql stable as $$
  select (auth.jwt()->>'sub')::uuid
$$;
grant usage on schema auth to authenticated;
create schema miauboxd_private;
create function miauboxd_private.books_client() returns boolean
language sql stable security invoker set search_path = '' as $$
  select coalesce(
    nullif(current_setting('request.headers', true), '')::jsonb ->> 'x-client-info', ''
  ) = 'miauboxd-books-v1'
$$;
revoke all on function miauboxd_private.books_client() from public;
grant execute on function miauboxd_private.books_client() to authenticated;
create schema miau_oauth_private;
create function miau_oauth_private.app_allowed(app text) returns boolean language sql stable
as $$ select (app = 'miauboxd' and auth.jwt()->>'client_id' = 'fixture-allowed')
  or (app = 'miau-treino' and auth.jwt()->>'client_id' = 'fixture-other' ) $$;
create function miau_oauth_private.pre_request() returns void language plpgsql security invoker
set search_path = '' as $$
declare route text := current_setting('request.path', true);
begin
  if auth.jwt()->>'client_id' is null then return; end if;
  if miau_oauth_private.app_allowed('miau-treino')
      and coalesce(route, '') = '/miau_backups' then return; end if;
  if not miau_oauth_private.app_allowed('miauboxd')
    or coalesce(route, '') not in ('/miau_backups', '/rpc/miau_backup_revision') then
    raise insufficient_privilege;
  end if;
end $$;
grant usage on schema miau_oauth_private to authenticated;

create table public.miau_backups (
  user_id uuid not null references auth.users(id) on delete cascade,
  app_id text not null,
  payload jsonb not null,
  revision bigint not null default 1,
  primary key (user_id, app_id)
);
alter table public.miau_backups enable row level security;
grant select, insert, update, delete on public.miau_backups to authenticated;
create policy existing_owner on public.miau_backups for all to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy existing_oauth on public.miau_backups as restrictive for all to authenticated
  using (auth.jwt()->>'client_id' is null or miau_oauth_private.app_allowed(app_id))
  with check (auth.jwt()->>'client_id' is null or miau_oauth_private.app_allowed(app_id));
create function public.fixture_bump_backup_revision() returns trigger language plpgsql
as $$ begin new.revision := old.revision + 1; return new; end $$;
create trigger fixture_revision before update on public.miau_backups
for each row execute function public.fixture_bump_backup_revision();

insert into auth.users values
 ('cafe0000-0000-4000-8000-000000000001'),
 ('cafe0000-0000-4000-8000-000000000002');
insert into public.miau_backups(user_id, app_id, payload) values
 ('cafe0000-0000-4000-8000-000000000001', 'miauboxd',
  '{"library":{"entries":[{"kind":"film","id":"f1"},{"kind":"book","id":"b1"},{"kind":"game","id":"g1"}]},"preferences":{"fixture":true}}'),
 ('cafe0000-0000-4000-8000-000000000001', 'miau-treino',
  '{"library":{"entries":[{"kind":"book","id":"unrelated"}]},"opaque":true}');

\ir ../batch_60_books_backup_compat.sql

begin;
set local role authenticated;
select set_config('request.jwt.claims',
 '{"sub":"cafe0000-0000-4000-8000-000000000001","client_id":"fixture-allowed"}', true);
select set_config('request.headers','{}',true);
do $$
begin
  if (select revision from public.miau_backups where app_id = 'miauboxd') is distinct from 2 then
    raise exception 'backfill did not advance normal CAS revision';
  end if;
  if (select payload #> '{library,entries}' from public.miau_backups where app_id = 'miauboxd')
     is distinct from '[{"kind":"film","id":"f1"},{"kind":"game","id":"g1"}]'::jsonb then
    raise exception 'legacy table leaked a book';
  end if;
  begin
    perform public.miauboxd_books_backup_fetch();
    raise exception 'legacy direct RPC unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  update public.miau_backups set payload =
    '{"library":{"entries":[{"kind":"film","id":"f2"},{"kind":"game","id":"g1"}]},"preferences":{"fixture":"legacy"}}'
    where app_id = 'miauboxd' and revision = 2;
  if not found then raise exception 'legacy CAS denied'; end if;
  begin
    update public.miau_backups set payload = '{"library":{"entries":[{"kind":"book"}]}}'
      where app_id = 'miauboxd';
    raise exception 'legacy inline book write unexpectedly succeeded';
  exception when invalid_parameter_value then null;
  end;
end $$;
select set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
select set_config('request.path','/rpc/miauboxd_books_backup_fetch',true);
select miau_oauth_private.pre_request();
select set_config('request.path','/rpc/miauboxd_books_backup_upload',true);
select miau_oauth_private.pre_request();
do $$
declare
  before jsonb := (select payload from public.miauboxd_books_backup_fetch());
  updated jsonb := '{"library":{"entries":[{"kind":"book","id":"b2"},{"kind":"anime","id":"a1"}]},"preferences":{}}';
begin
  if before #> '{library,entries}' is distinct from '[{"kind":"film","id":"f2"},{"kind":"book","id":"b1"},{"kind":"game","id":"g1"}]'::jsonb
     or before #>> '{preferences,fixture}' is distinct from 'legacy' then
    raise exception 'legacy save did not preserve book and ordering';
  end if;
  if exists (select from public.miauboxd_books_backup_upload(updated, 2)) then
    raise exception 'stale update accepted';
  end if;
  if (select revision from public.miauboxd_books_backup_upload(updated, 3)) is distinct from 4 then
    raise exception 'capable owner update failed';
  end if;
  if (select payload from public.miauboxd_books_backup_fetch()) is distinct from updated then
    raise exception 'capable round-trip changed the payload';
  end if;
end $$;
select set_config('request.jwt.claims',
 '{"sub":"cafe0000-0000-4000-8000-000000000002","client_id":"fixture-other"}', true);
do $$
begin
  if exists (select from public.miauboxd_books_backup_fetch())
     or exists (select from miauboxd_private.backup_books) then
    raise exception 'other account accessed sidecar';
  end if;
  begin
    perform miau_oauth_private.pre_request();
    raise exception 'wrong OAuth client passed';
  exception when insufficient_privilege then null;
  end;
end $$;
select set_config('request.jwt.claims',
 '{"sub":"cafe0000-0000-4000-8000-000000000001","client_id":"fixture-allowed"}', true);
delete from public.miau_backups where app_id = 'miauboxd' and revision = 4;
do $$
begin
  if exists (select from miauboxd_private.backup_books) then
    raise exception 'explicit deletion did not cascade';
  end if;
end $$;
reset role;
do $$
begin
  if not exists (select from public.miau_backups where app_id = 'miau-treino'
      and revision = 1 and payload ->> 'opaque' = 'true') then
    raise exception 'a different app was mutated';
  end if;
end $$;
rollback;
