-- OAuth Server: native device registration and current friends feed only.
-- Does not grant service-role RPCs, turn on FCM, or change any existing client.
begin;
do $migration$
declare
  body text;
  anchor constant text := '  if not miau_oauth_private.app_allowed(''miauboxd'') or';
  marker constant text := '-- MIAUBOXD_FRIEND_ACTIVITY_OAUTH_SCOPE_V1';
  routes constant text := $routes$
  -- MIAUBOXD_FRIEND_ACTIVITY_OAUTH_SCOPE_V1
  if (
    (route = '/miauboxd_android_push_devices' and current_setting('request.method', true) in ('POST','DELETE'))
    or (current_setting('request.method', true) = 'POST' and route in (
      '/rpc/miauboxd_friendship_status',
      '/rpc/miauboxd_friendship_change',
      '/rpc/miauboxd_my_friends',
      '/rpc/miauboxd_friendship_inbox',
      '/rpc/miauboxd_friend_feed_v1',
      '/rpc/miauboxd_social_feed_v2'
    ))
  ) and miau_oauth_private.app_allowed('miauboxd') then
    return;
  end if;
$routes$;
  f text;
  proc regprocedure;
  rel text;
begin
  select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) into body;
  if body is null or position('if auth.jwt()->>''client_id'' is null then return; end if;' in body)=0
      or length(body)-length(replace(body,anchor,''))<>length(anchor) then
    raise exception 'Unexpected OAuth pre-request hook; abort';
  end if;

  -- Refuse to expose a table unless its owner policy and app-scope RLS are verified.
  foreach rel in array array['miauboxd_android_push_devices','miauboxd_friendships'] loop
    if not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='public' and c.relname=rel and c.relrowsecurity) then
      raise exception 'Missing RLS on %',rel;
    end if;
  end loop;
  if (select count(*) from pg_policies where schemaname='public'
      and tablename='miauboxd_android_push_devices'
      and policyname in ('android_push_own_select','android_push_own_insert','android_push_own_update','android_push_own_delete'))<>4
    or not exists(select 1 from pg_policies where schemaname='public'
      and tablename='miauboxd_android_push_devices' and policyname='miau_oauth_pilot_guard'
      and permissive='RESTRICTIVE' and roles='{authenticated}'::name[]
      and cmd='ALL' and qual like '%miau_oauth_private.app_allowed(''miauboxd''::text)%'
      and with_check like '%miau_oauth_private.app_allowed(''miauboxd''::text)%')
    or not exists(select 1 from pg_policies where schemaname='public'
      and tablename='miauboxd_friendships' and policyname='friendship_members'
      and cmd='SELECT' and qual like '%auth.uid()%') then
    raise exception 'Owner or app-scope policy missing; abort';
  end if;

  -- Only the existing app-facing functions. All service-role push / lease
  -- functions stay absent from the API route allowlist.
  foreach f in array array[
    'public.miauboxd_friendship_status(uuid)',
    'public.miauboxd_friendship_change(uuid,text,uuid)',
    'public.miauboxd_my_friends(integer)',
    'public.miauboxd_friendship_inbox(integer)',
    'public.miauboxd_friend_feed_v1(boolean,integer,integer,uuid,text)',
    'public.miauboxd_social_feed_v2(boolean,integer,integer,uuid,text)'
  ] loop
    proc := to_regprocedure(f);
    if proc is null or not has_function_privilege('authenticated',proc,'EXECUTE')
      or has_function_privilege('anon',proc,'EXECUTE')
      or position('auth.uid()' in pg_get_functiondef(proc))=0 then
      raise exception 'Missing or unexpected app RPC %',f;
    end if;
  end loop;

  if position(marker in body)=0 then
    -- Avoid introducing a weaker duplicate of existing, differently scoped rules.
    if exists(select 1 from unnest(array[
        '/miauboxd_android_push_devices','/rpc/miauboxd_friendship_status',
        '/rpc/miauboxd_friendship_change','/rpc/miauboxd_my_friends',
        '/rpc/miauboxd_friendship_inbox','/rpc/miauboxd_friend_feed_v1',
        '/rpc/miauboxd_social_feed_v2']) r
        where position(quote_literal(r) in body)>0) then
      raise exception 'An OAuth route already exists; review scope before applying';
    end if;
    execute replace(body,anchor,routes||anchor);
  elsif position(routes in body)=0 then
    raise exception 'OAuth scope marker exists but block differs; review before applying';
  end if;

  -- Defense in depth for the existing membership policy. No table route is
  -- granted for friendships (native kind 8 actions remain a separate task).
  if not exists(select 1 from pg_policies where schemaname='public'
    and tablename='miauboxd_friendships' and policyname='miau_oauth_friendship_guard') then
    create policy miau_oauth_friendship_guard on public.miauboxd_friendships
      as restrictive for select to authenticated
      using ((select miau_oauth_private.app_allowed('miauboxd')));
  elsif not exists(select 1 from pg_policies where schemaname='public'
    and tablename='miauboxd_friendships' and policyname='miau_oauth_friendship_guard'
    and permissive='RESTRICTIVE' and cmd='SELECT' and roles='{authenticated}'::name[]
    and qual like '%miau_oauth_private.app_allowed(''miauboxd''::text)%') then
    raise exception 'Unexpected existing friendship OAuth policy; abort';
  end if;
end $migration$;
notify pgrst,'reload schema';
commit;
