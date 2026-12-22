\set ON_ERROR_STOP on
-- Run only in a disposable social-test database after batch_61_friendships.sql.
-- Existing SQL fixture users A, B, C are synthetic IDs.
begin;
create schema miau_oauth_private;
grant usage on schema miau_oauth_private to authenticated, anon, service_role;
create table auth.oauth_clients(id uuid primary key);
create table auth.sessions(id uuid primary key,user_id uuid,oauth_client_id uuid,not_after timestamptz);
create table auth.oauth_consents(client_id uuid,user_id uuid,revoked_at timestamptz);
create table miau_oauth_private.clients(client_id uuid primary key,app_id text,enabled boolean);
create or replace function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb
$$;
grant execute on function auth.jwt() to authenticated, anon, service_role;
create function miau_oauth_private.app_allowed(required_app text)
returns boolean language sql stable security definer set search_path='' as $$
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
grant execute on function miau_oauth_private.app_allowed(text) to authenticated, anon, service_role;
-- Representative pre-request hook. In addition this test is run against the
-- exact hosted hook definition in the operator's disposable workbench.
create function miau_oauth_private.pre_request()
returns void language plpgsql security invoker set search_path='' as $$
declare route text:=current_setting('request.path',true);
begin
  if auth.jwt()->>'client_id' is null then return; end if;
  if miau_oauth_private.app_allowed('miau-treino') and route='/rpc/gymiau_action' then return; end if;
  if not miau_oauth_private.app_allowed('miauboxd') or
      coalesce(route,'') not in ('/miau_backups','/rpc/miauboxd_social_counts') then
    raise insufficient_privilege using message='OAuth app access not allowed';
  end if;
end
$$;
revoke all on function miau_oauth_private.pre_request() from public;
grant execute on function miau_oauth_private.pre_request() to authenticated, anon, service_role;
create policy miau_oauth_pilot_guard on public.miauboxd_android_push_devices as restrictive
for all to authenticated using ((select miau_oauth_private.app_allowed('miauboxd')))
with check ((select miau_oauth_private.app_allowed('miauboxd')));
-- Fake client IDs intentionally unrelated to the deployed clients.
insert into auth.oauth_clients values
 ('00000000-0000-0000-0000-000000000011'),('00000000-0000-0000-0000-000000000012'),
 ('00000000-0000-0000-0000-000000000013'),('00000000-0000-0000-0000-000000000014');
insert into miau_oauth_private.clients values
 ('00000000-0000-0000-0000-000000000011','miauboxd',true),
 ('00000000-0000-0000-0000-000000000012','miau-treino',true),
 ('00000000-0000-0000-0000-000000000014','miauboxd',false);
insert into auth.sessions values
 ('00000000-0000-0000-0000-000000000021','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000011',null),
 ('00000000-0000-0000-0000-000000000022','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000012',null),
 ('00000000-0000-0000-0000-000000000023','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000013',null),
 ('00000000-0000-0000-0000-000000000024','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000014',null);
insert into auth.oauth_consents
select oauth_client_id,user_id,null from auth.sessions;
-- Prepare real social rows via the normal app RPCs, using password sessions.
set local role authenticated;
select set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
select set_config('request.jwt.claims','{}',true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable)
values('oauth_push_a','OAuth Test A',false,true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable)
values('oauth_push_b','OAuth Test B',false,true);
insert into public.miauboxd_android_push_devices(user_id,device_id,token)
values(auth.uid(),'20000000-0000-0000-0000-000000000002','fictional-device-token-b');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.miauboxd_friendship_change('00000000-0000-0000-0000-000000000002','request');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.miauboxd_friendship_change('00000000-0000-0000-0000-000000000001','accept',
  (select request_id from public.miauboxd_friendship_status('00000000-0000-0000-0000-000000000001')));
reset role;
commit;

\ir ../hosted/batch_61_friend_activity_oauth_scope.sql
\ir ../hosted/batch_61_friend_activity_oauth_scope.sql
-- New scope only; no production data or runtime credentials.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
-- Password / direct social provider token without a server OAuth client:
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001"}',true);
select set_config('request.path','/miauboxd_android_push_devices',true);
select set_config('request.method','POST',true);
select miau_oauth_private.pre_request();
-- Approved Miauboxd OAuth token with a live session and consent.
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001","client_id":"00000000-0000-0000-0000-000000000011","session_id":"00000000-0000-0000-0000-000000000021"}',true);
do $$ declare r text; m text;
begin
  foreach r in array array[
    '/rpc/miauboxd_friendship_status','/rpc/miauboxd_friendship_change',
    '/rpc/miauboxd_my_friends','/rpc/miauboxd_friendship_inbox',
    '/rpc/miauboxd_friend_feed_v1','/rpc/miauboxd_social_feed_v2'
  ] loop
    perform set_config('request.path',r,true);
    perform set_config('request.method','POST',true);
    perform miau_oauth_private.pre_request();
    perform set_config('request.method','GET',true);
    begin perform miau_oauth_private.pre_request(); raise exception 'Unexpected GET on %',r;
      exception when insufficient_privilege then null; end;
  end loop;
  perform set_config('request.path','/miauboxd_android_push_devices',true);
  foreach m in array array['POST','DELETE'] loop
    perform set_config('request.method',m,true);
    perform miau_oauth_private.pre_request();
  end loop;
  foreach m in array array['GET','PATCH','PUT','HEAD','OPTIONS'] loop
    perform set_config('request.method',m,true);
    begin perform miau_oauth_private.pre_request(); raise exception 'Unexpected device method %',m;
      exception when insufficient_privilege then null; end;
  end loop;
  perform set_config('request.method','POST',true);
  foreach r in array array[
    '/rpc/miauboxd_android_friend_activity_collect',
    '/rpc/miauboxd_android_friend_activity_target','/rpc/miauboxd_friend_activity_eligible',
    '/rpc/miauboxd_android_push_claim','/rpc/miauboxd_android_friend_invite_target',
    '/rpc/miauboxd_friend_feed_v1_unknown','/miauboxd_friendships','/rpc/gymiau_action'
  ] loop
    perform set_config('request.path',r,true);
    begin perform miau_oauth_private.pre_request(); raise exception 'Unexpected route %',r;
      exception when insufficient_privilege then null; end;
  end loop;
  perform set_config('request.path','/rpc/miauboxd_social_counts',true);
  perform miau_oauth_private.pre_request(); -- existing route retained
  -- Cumulative own-device RLS: insert/merge only the caller, not B.
  insert into public.miauboxd_android_push_devices(user_id,device_id,token)
    values(auth.uid(),'20000000-0000-0000-0000-000000000001','fictional-device-token-a')
    on conflict(user_id,device_id) do update set token=excluded.token;
  if (select count(*) from public.miauboxd_android_push_devices)<>1 then
    raise exception 'Cross-user device read';
  end if;
  begin
    insert into public.miauboxd_android_push_devices(user_id,device_id,token)
      values('00000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000004','fictional-foreign-token');
    raise exception 'Cross-user device insert';
    exception when insufficient_privilege then null;
  end;
  delete from public.miauboxd_android_push_devices where user_id='00000000-0000-0000-0000-000000000002';
  if found then raise exception 'Cross-user device delete'; end if;
  if (select count(*) from public.miauboxd_friendships)<>1 then
    raise exception 'Valid accepted friendship unavailable';
  end if;
end $$;
-- The same identity using another app client cannot register or see friendships.
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001","client_id":"00000000-0000-0000-0000-000000000012","session_id":"00000000-0000-0000-0000-000000000022"}',true);
do $$ declare r text;
begin
  foreach r in array array['/miauboxd_android_push_devices','/rpc/miauboxd_friendship_change','/rpc/miauboxd_friend_feed_v1'] loop
    perform set_config('request.path',r,true);
    perform set_config('request.method','POST',true);
    begin perform miau_oauth_private.pre_request(); raise exception 'Cross-app route %',r;
      exception when insufficient_privilege then null; end;
  end loop;
  if exists(select 1 from public.miauboxd_android_push_devices)
     or exists(select 1 from public.miauboxd_friendships) then raise exception 'Cross-app RLS read'; end if;
  perform set_config('request.path','/rpc/gymiau_action',true);
  perform miau_oauth_private.pre_request();
end $$;
-- Unknown and disabled client, wrong session, revoked consent, and expired
-- session are checked against exactly the same device and friends routes.
do $$ declare claims text; route text;
begin
  foreach claims in array array[
    '{"sub":"00000000-0000-0000-0000-000000000001","client_id":"00000000-0000-0000-0000-000000000013","session_id":"00000000-0000-0000-0000-000000000023"}',
    '{"sub":"00000000-0000-0000-0000-000000000001","client_id":"00000000-0000-0000-0000-000000000014","session_id":"00000000-0000-0000-0000-000000000024"}',
    '{"sub":"00000000-0000-0000-0000-000000000001","client_id":"00000000-0000-0000-0000-000000000011","session_id":"00000000-0000-0000-0000-000000000000"}'
  ] loop
    perform set_config('request.jwt.claims',claims,true);
    foreach route in array array['/miauboxd_android_push_devices','/rpc/miauboxd_friend_feed_v1'] loop
      perform set_config('request.path',route,true);
      perform set_config('request.method','POST',true);
      begin perform miau_oauth_private.pre_request(); raise exception 'Invalid client/session allowed';
        exception when insufficient_privilege then null; end;
    end loop;
  end loop;
end $$;
reset role;
update auth.oauth_consents set revoked_at=now() where client_id='00000000-0000-0000-0000-000000000011';
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001","client_id":"00000000-0000-0000-0000-000000000011","session_id":"00000000-0000-0000-0000-000000000021"}',true);
do $$ begin
  perform set_config('request.path','/miauboxd_android_push_devices',true);
  perform set_config('request.method','POST',true);
  begin perform miau_oauth_private.pre_request(); raise exception 'Revoked consent allowed';
    exception when insufficient_privilege then null; end;
  if exists(select 1 from public.miauboxd_android_push_devices)
     or exists(select 1 from public.miauboxd_friendships) then raise exception 'Revoked consent RLS '; end if;
end $$;
reset role;
update auth.oauth_consents set revoked_at=null where client_id='00000000-0000-0000-0000-000000000011';
update auth.sessions set not_after=now()-interval '1 minute'
where id='00000000-0000-0000-0000-000000000021';
set local role authenticated;
do $$ begin
  perform set_config('request.path','/rpc/miauboxd_friend_feed_v1',true);
  perform set_config('request.method','POST',true);
  begin perform miau_oauth_private.pre_request(); raise exception 'Expired session allowed';
    exception when insufficient_privilege then null; end;
  if exists(select 1 from public.miauboxd_friendships) then raise exception 'Expired session RLS'; end if;
end $$;
reset role;
rollback;
select 'PASS: friend activity OAuth routes, method limits, RLS, cross-app, consent and session isolation' as result;
