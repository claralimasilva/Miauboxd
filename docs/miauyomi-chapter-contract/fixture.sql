-- Run against a fresh disposable PostgreSQL 17 database only.
\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create role service_role;
create schema auth;
create table auth.users(id uuid primary key);
create table auth.oauth_clients(id uuid primary key);
create table auth.sessions(id uuid primary key, oauth_client_id uuid, user_id uuid, not_after timestamptz);
create table auth.oauth_consents(client_id uuid, user_id uuid, revoked_at timestamptz);
create function auth.jwt() returns jsonb language sql stable as $$
 select coalesce(nullif(current_setting('request.jwt.claims',true), '')::jsonb,'{}'::jsonb)
$$;
create function auth.uid() returns uuid language sql stable as $$
 select (auth.jwt()->>'sub')::uuid
$$;
grant usage on schema auth to authenticated, anon, service_role;

create schema miau_oauth_private;
create table miau_oauth_private.clients(client_id uuid primary key references auth.oauth_clients(id), app_id text, enabled boolean);
alter table miau_oauth_private.clients enable row level security;
grant usage on schema miau_oauth_private to authenticated, anon, service_role;
-- Existing verified app_allowed logic (docs/batch-52/oauth-pilot-staging.sql).
create function miau_oauth_private.app_allowed(required_app text)
returns boolean language sql stable security definer set search_path = ''
as $$
 select case when (select auth.jwt()->>'client_id') is null then true
 else exists (
  select 1 from miau_oauth_private.clients c
  join auth.sessions s on s.oauth_client_id=c.client_id
  join auth.oauth_consents g on g.client_id=c.client_id and g.user_id=s.user_id
  where c.enabled and c.app_id=required_app
    and c.client_id::text=(select auth.jwt()->>'client_id')
    and s.id::text=(select auth.jwt()->>'session_id')
    and s.user_id=(select auth.uid())
    and (s.not_after is null or s.not_after>now())
    and g.revoked_at is null
 ) end
$$;
revoke all on function miau_oauth_private.app_allowed(text) from public;
grant execute on function miau_oauth_private.app_allowed(text) to authenticated;
\ir ../../supabase/sql/tests/fixtures/pre_request_after_67.sql
grant execute on function miau_oauth_private.pre_request() to authenticated;

create schema miauboxd_private;
create table public.miau_backups(user_id uuid not null references auth.users(id), app_id text not null, payload jsonb not null, primary key(user_id,app_id));
alter table public.miau_backups enable row level security;
grant select on public.miau_backups to authenticated;
create policy owner_only on public.miau_backups for select to authenticated using(user_id=auth.uid());
create policy app_only on public.miau_backups as restrictive for select to authenticated using(miau_oauth_private.app_allowed(app_id));
-- Existing v60 sidecar schema, with original authenticated own policy.
create table miauboxd_private.backup_books(
 user_id uuid not null, app_id text not null check(app_id='miauboxd'),
 entries jsonb not null check(jsonb_typeof(entries)='array'),
 primary key(user_id,app_id), foreign key(user_id,app_id) references public.miau_backups(user_id,app_id) on delete cascade
);
alter table miauboxd_private.backup_books enable row level security;
grant usage on schema miauboxd_private to authenticated;
grant select,insert,update,delete on miauboxd_private.backup_books to authenticated;
create policy owner_books on miauboxd_private.backup_books for all to authenticated
using(user_id=auth.uid()) with check(user_id=auth.uid());

insert into auth.users values
 ('00000000-0000-4000-8000-000000000001'),('00000000-0000-4000-8000-000000000002');
insert into auth.oauth_clients values
 ('10000000-0000-4000-8000-000000000001'),('10000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000003'),('10000000-0000-4000-8000-000000000004');
insert into miau_oauth_private.clients values
 ('10000000-0000-4000-8000-000000000001','miauyomi',true),
 ('10000000-0000-4000-8000-000000000002','miauboxd',true),
 ('10000000-0000-4000-8000-000000000003','miaugic',true),
 ('10000000-0000-4000-8000-000000000004','miauyomi',true);
insert into auth.sessions values
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',now()+interval '1 day'),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',now()+interval '1 day'),
 ('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001',now()+interval '1 day'),
 ('20000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',now()+interval '1 day'),
 ('20000000-0000-4000-8000-000000000005','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',now()-interval '1 day'),
 ('20000000-0000-4000-8000-000000000006','10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000002',now()+interval '1 day'),
 ('20000000-0000-4000-8000-000000000007','10000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001',now()+interval '1 day');
insert into auth.oauth_consents select distinct oauth_client_id,user_id,null::timestamptz from auth.sessions;

insert into public.miau_backups values
 ('00000000-0000-4000-8000-000000000001','miauboxd','{"private":"do-not-return-A","library":{"entries":[]}}'),
 ('00000000-0000-4000-8000-000000000002','miauboxd','{"private":"do-not-return-B","library":{"entries":[]}}'),
 ('00000000-0000-4000-8000-000000000001','miau-treino','{"private":"do-not-return-other-app"}');
insert into miauboxd_private.backup_books values
 ('00000000-0000-4000-8000-000000000001','miauboxd',
 '[{"position":0,"entry":{"id":"mal:manga:42","kind":"book","title":"Same Title","bookAuthor":"A","source":"AniList","bookPublisher":"Publisher","bookLanguage":"pt","releaseYear":"2020","externalIds":["anilist:manga:70","mal:manga:42","fake:1"],"review":"private-review","history":[1],"progress":17}},
   {"position":1,"entry":{"id":"own-other","kind":"book","title":"Same Title","bookAuthor":"B","source":"Kitsu","externalIds":["kitsu:manga:42"]}},
   {"position":2,"entry":{"id":"own-text","kind":"book","title":"Same Title","bookAuthor":"A"}},
   {"position":3,"entry":{"id":"own-comic","kind":"book","title":"Unknown Catalog","platforms":["HQ"]}},
   {"position":4,"entry":{"id":"fanfic","kind":"book","title":"Unknown Catalog","bookFanfic":true,"platforms":["HQ"]}},
   {"position":9,"entry":{"id":"rooted-subject","kind":"book","title":"Rooted Comic","genres":["Comics & Graphic Novels / Manga / General"]}}]'),
 ('00000000-0000-4000-8000-000000000002','miauboxd','[{"position":0,"entry":{"id":"other-owner","kind":"book","title":"Same Title","externalIds":["mal:manga:42"]}}]');

-- Existing v60 read RPC and its client marker, copied from the two v60
-- SQL files. Instantiate the route, not a missing-route 404 or API mock.
alter table public.miau_backups add column revision bigint not null default 1;
create function miauboxd_private.books_client()
returns boolean language sql stable security invoker set search_path=''
as $fn$
  select coalesce(
    (nullif(current_setting('request.headers', true), '')::jsonb ->> 'x-client-info') = 'miauboxd-books-v1',
    false
  );
$fn$;
revoke all on function miauboxd_private.books_client() from public,anon,authenticated;
grant execute on function miauboxd_private.books_client() to authenticated;

create function public.miauboxd_books_backup_fetch()
returns table (revision bigint, payload jsonb)
language plpgsql stable security invoker set search_path = ''
as $fn$
declare
  backup record;
  combined jsonb;
  item record;
  book_position integer;
begin
  if auth.uid() is null or not coalesce(miauboxd_private.books_client(), false) then
    raise exception 'Miauboxd books client required' using errcode = '42501';
  end if;

  select b.revision, b.payload, coalesce(s.entries, '[]'::jsonb) as books
    into backup
    from public.miau_backups b
    left join miauboxd_private.backup_books s
      on s.user_id = b.user_id and s.app_id = b.app_id
   where b.user_id = auth.uid() and b.app_id = 'miauboxd';
  if not found then return; end if;

  combined := backup.payload #> '{library,entries}';
  if jsonb_typeof(combined) is distinct from 'array' then
    raise exception 'Malformed Miauboxd backup' using errcode = '22023';
  end if;
  for item in select b.value from jsonb_array_elements(backup.books) with ordinality b(value, n) order by b.n loop
    book_position := (item.value ->> 'position')::integer;
    if book_position >= jsonb_array_length(combined) then
      combined := combined || jsonb_build_array(item.value -> 'entry');
    else
      combined := jsonb_insert(combined, array[book_position::text], item.value -> 'entry');
    end if;
  end loop;
  return query select backup.revision::bigint, jsonb_set(backup.payload, '{library,entries}', combined);
end;
$fn$;
revoke all on function public.miauboxd_books_backup_fetch() from public, anon, service_role;
grant execute on function public.miauboxd_books_backup_fetch() to authenticated;

\if :{?MIAU_HOSTED_FIXTURE}
\ir ../miauyomi-selection-receipt/hosted_role_fixture.sql
\endif
\ir ../miauyomi-monitor-candidate/auth_bridge.sql
\ir candidate.sql
