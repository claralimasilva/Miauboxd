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
 ('10000000-0000-4000-8000-000000000003');
insert into miau_oauth_private.clients values
 ('10000000-0000-4000-8000-000000000001','miauyomi',true),
 ('10000000-0000-4000-8000-000000000002','miauboxd',true),
 ('10000000-0000-4000-8000-000000000003','miaugic',true);
insert into auth.sessions values
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',now()+interval '1 day'),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',now()+interval '1 day'),
 ('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001',now()+interval '1 day'),
 ('20000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',now()+interval '1 day'),
 ('20000000-0000-4000-8000-000000000005','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',now()-interval '1 day');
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
   {"position":4,"entry":{"id":"fanfic","kind":"book","title":"Unknown Catalog","bookFanfic":true,"platforms":["HQ"]}}]'),
 ('00000000-0000-4000-8000-000000000002','miauboxd','[{"position":0,"entry":{"id":"other-owner","kind":"book","title":"Same Title","externalIds":["mal:manga:42"]}}]');

\ir candidate.sql

-- Roles, grants and RLS are part of the contract, not just SQL output checks.
do $$
begin
 if exists(select 1 from pg_roles where rolname in ('miauboxd_match_reader','miauboxd_match_consent_writer')
           and (rolcanlogin or rolbypassrls or rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolinherit)) then
   raise exception 'unsafe role flags';
 end if;
 if pg_has_role('authenticated','miauboxd_match_reader','MEMBER')
    or pg_has_role('authenticated','miauboxd_match_consent_writer','MEMBER')
    or pg_has_role('service_role','miauboxd_match_reader','MEMBER')
    or has_schema_privilege('miauboxd_match_reader','public','CREATE')
    or has_table_privilege('miauboxd_match_reader','public.miau_backups','SELECT')
    or has_table_privilege('miauboxd_match_reader','miauboxd_private.backup_books','UPDATE')
    or has_table_privilege('miauboxd_match_consent_writer','miauboxd_private.backup_books','SELECT')
    or has_table_privilege('authenticated','miauboxd_private.miauyomi_match_consent','SELECT')
    or has_function_privilege('anon','public.miauboxd_miauyomi_match_v1(text[],text,text,text,integer)','EXECUTE') then
   raise exception 'unsafe permissions';
 end if;
 if not has_column_privilege('miauboxd_match_reader','miauboxd_private.backup_books','entries','SELECT') then
   raise exception 'missing scoped reader column';
 end if;
end $$;

-- Request simulation: signed JWT is provided by Auth in deployment.
-- The fixture sets synthetic claims directly and never contacts Auth.
create function pg_temp.claims(p_owner integer, p_client integer, p_session integer)
returns void language plpgsql as $$
begin
 perform set_config('request.jwt.claims',jsonb_build_object(
  'sub',format('00000000-0000-4000-8000-%s',lpad(p_owner::text,12,'0')),
  'client_id',format('10000000-0000-4000-8000-%s',lpad(p_client::text,12,'0')),
  'session_id',format('20000000-0000-4000-8000-%s',lpad(p_session::text,12,'0'))
 )::text,false);
end $$;
create function pg_temp.denied(statement text) returns void language plpgsql as $$
begin
 execute statement;
 raise exception 'expected insufficient_privilege: %',statement;
exception when insufficient_privilege then null;
end $$;
create function pg_temp.invalid(statement text) returns void language plpgsql as $$
begin
 execute statement;
 raise exception 'expected invalid_parameter_value: %',statement;
exception when invalid_parameter_value then null;
end $$;

set role authenticated;
select pg_temp.claims(1,1,1);
select set_config('request.path','/rpc/miauboxd_miauyomi_match_v1',false);
select set_config('request.method','POST',false);
select miau_oauth_private.pre_request();
select pg_temp.denied($$select * from public.miauboxd_miauyomi_match_v1(array['mal:manga:42'])$$);
-- Client cannot self-authorize.
select set_config('request.path','/rpc/miauboxd_miauyomi_match_consent_v1',false);
select pg_temp.denied('select miau_oauth_private.pre_request()');
select pg_temp.denied('select public.miauboxd_miauyomi_match_consent_v1(true)');
-- Explicit owner opt-in from Miauboxd account.
select pg_temp.claims(1,2,2);
select miau_oauth_private.pre_request();
select public.miauboxd_miauyomi_match_consent_v1(true);
select pg_temp.claims(1,1,1);
select set_config('request.path','/rpc/miauboxd_miauyomi_match_v1',false);
select miau_oauth_private.pre_request();
do $$
declare actual jsonb;
begin
 select to_jsonb(c) into strict actual from public.miauboxd_miauyomi_match_v1(array['mal:manga:42']) c;
 if actual->>'record_id' <> 'mal:manga:42'
    or actual->'external_ids' <> '["anilist:manga:70","mal:manga:42"]'::jsonb
    or actual ?| array['progress','history','review','payload','user_id']
    or actual::text like '%private%' then raise exception 'bad projection %',actual; end if;
 if (select count(*) from public.miauboxd_miauyomi_match_v1(p_title=>'Same Title'))<>2 then
   raise exception 'ambiguous work not preserved or text work included';
 end if;
 if (select record_id from public.miauboxd_miauyomi_match_v1(p_title=>'Same Title',p_author=>'B')) <> 'own-other' then
   raise exception 'metadata filter failed';
 end if;
 if (select count(*) from public.miauboxd_miauyomi_match_v1(p_title=>'Unknown Catalog'))<>1 then
   raise exception 'explicit comic metadata fallback failed';
 end if;
 if (select count(*) from public.miauboxd_miauyomi_match_v1(p_title=>'Same Title',p_limit=>1))<>1
    or (select more_candidates from public.miauboxd_miauyomi_match_v1(p_title=>'Same Title',p_limit=>1)) is distinct from true then
   raise exception 'limit failed';
 end if;
end $$;
select pg_temp.invalid('select * from public.miauboxd_miauyomi_match_v1()');
select pg_temp.invalid($select * from public.miauboxd_miauyomi_match_v1(p_title=>'%')$);
select pg_temp.invalid($$select * from public.miauboxd_miauyomi_match_v1(array['mal:42'])$$);
select pg_temp.invalid($$select * from public.miauboxd_miauyomi_match_v1(array['mal:manga:42'],p_title=>'Same Title')$$);
select pg_temp.invalid($$select * from public.miauboxd_miauyomi_match_v1(p_title=>'Same Title',p_limit=>6)$$);
select set_config('request.method','GET',false);
select pg_temp.denied('select miau_oauth_private.pre_request()');
select pg_temp.denied($$select * from public.miauboxd_miauyomi_match_v1(array['mal:manga:42'])$$);
select set_config('request.method','POST',false);
select set_config('request.path','/miau_backups',false);
select pg_temp.denied('select miau_oauth_private.pre_request()');
select set_config('request.path','/rpc/miauboxd_books_backup_fetch',false);
select pg_temp.denied('select miau_oauth_private.pre_request()');
select set_config('request.path','/rpc/miauboxd_miauyomi_match_v1',false);
select pg_temp.claims(2,1,4);
select pg_temp.denied($$select * from public.miauboxd_miauyomi_match_v1(array['mal:manga:42'])$$);
select pg_temp.claims(1,1,5);
select pg_temp.denied('select miau_oauth_private.pre_request()');
select pg_temp.denied($$select * from public.miauboxd_miauyomi_match_v1(array['mal:manga:42'])$$);
select pg_temp.claims(1,9,1);
select pg_temp.denied('select miau_oauth_private.pre_request()');
select pg_temp.denied($select * from public.miauboxd_miauyomi_match_v1(array['mal:manga:42'])$);
select pg_temp.claims(2,1,1);
select pg_temp.denied('select miau_oauth_private.pre_request()');
select pg_temp.claims(1,3,3);
select pg_temp.denied('select miau_oauth_private.pre_request()');
select pg_temp.denied($$select * from public.miauboxd_miauyomi_match_v1(array['mal:manga:42'])$$);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001"}',false);
select pg_temp.denied('select miau_oauth_private.pre_request()');
select pg_temp.denied($$select * from public.miauboxd_miauyomi_match_v1(array['mal:manga:42'])$$);
select pg_temp.claims(1,1,1);
reset role;
update auth.oauth_consents set revoked_at=now() where user_id='00000000-0000-4000-8000-000000000001' and client_id='10000000-0000-4000-8000-000000000001';
set role authenticated;
select pg_temp.denied('select miau_oauth_private.pre_request()');
select pg_temp.denied($$select * from public.miauboxd_miauyomi_match_v1(array['mal:manga:42'])$$);
reset role;
update auth.oauth_consents set revoked_at=null;
set role authenticated;
select pg_temp.claims(1,2,2);
select set_config('request.path','/rpc/miauboxd_miauyomi_match_consent_v1',false);
select public.miauboxd_miauyomi_match_consent_v1(false);
select pg_temp.claims(1,1,1);
select set_config('request.path','/rpc/miauboxd_miauyomi_match_v1',false);
select pg_temp.denied($$select * from public.miauboxd_miauyomi_match_v1(array['mal:manga:42'])$$);
reset role;
select 'monitor candidate fixture passed' as result;
