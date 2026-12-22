begin;
do $migration$
declare
  body text;
  anchor constant text := '  if not miau_oauth_private.app_allowed(''miauboxd'') or';
  marker constant text := '-- MIAUBOXD_CURRENT_ROUTES_OAUTH_SCOPE_V1';
  routes constant text := $routes$
  -- MIAUBOXD_CURRENT_ROUTES_OAUTH_SCOPE_V1
  if (
    (current_setting('request.method', true) = 'GET' and route in (
      '/miauboxd_award_suggestions',
      '/miauboxd_friendships'
    )) or (current_setting('request.method', true) = 'POST'
      and route = '/rpc/miauboxd_welcome_suggestions')
  ) and miau_oauth_private.app_allowed('miauboxd') then
    return;
  end if;
$routes$;
  p regprocedure := to_regprocedure('public.miauboxd_welcome_suggestions()');
  rel text;
begin
  select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) into body;
  if body is null or position('if auth.jwt()->>''client_id'' is null then return; end if;' in body)=0
    or position('-- MIAUBOXD_JUNTOS_OAUTH_SCOPE_V1' in body)=0
    or length(body)-length(replace(body,anchor,''))<>length(anchor) then
    raise exception 'Unexpected OAuth pre-request hook; abort';
  end if;
  foreach rel in array array['miauboxd_award_suggestions','miauboxd_friendships','miauboxd_social_profiles'] loop
    if not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname=rel and c.relrowsecurity and has_table_privilege('authenticated',c.oid,'SELECT') and not has_table_privilege('anon',c.oid,'SELECT')) then
      raise exception 'Missing RLS or read ACL on %',rel;
    end if;
  end loop;
  foreach rel in array array['miauboxd_award_suggestions','miauboxd_friendships'] loop
    if has_table_privilege('authenticated',format('public.%I',rel),'INSERT') or has_table_privilege('authenticated',format('public.%I',rel),'UPDATE') or has_table_privilege('authenticated',format('public.%I',rel),'DELETE') then raise exception 'Unexpected write ACL on %',rel; end if;
  end loop;
  if not exists(select 1 from pg_policies where schemaname='public' and tablename='miauboxd_award_suggestions' and policyname='award_suggestion_own_read' and cmd='SELECT' and roles='{authenticated}'::name[] and qual like '%user_id%auth.uid()%' and qual like '%is_anonymous%' and qual like '%miau_oauth_private.app_allowed(''miauboxd''::text)%')
    or not exists(select 1 from pg_policies where schemaname='public' and tablename='miauboxd_friendships' and policyname='friendship_members' and cmd='SELECT' and roles='{authenticated}'::name[] and qual like '%auth.uid()%member_low%auth.uid()%member_high%' and qual like '%is_blocked%')
    or not exists(select 1 from pg_policies where schemaname='public' and tablename='miauboxd_friendships' and policyname='miau_oauth_friendship_guard' and permissive='RESTRICTIVE' and cmd='SELECT' and roles='{authenticated}'::name[] and qual like '%miau_oauth_private.app_allowed(''miauboxd''::text)%')
    or not exists(select 1 from pg_policies where schemaname='public' and tablename='miauboxd_social_profiles' and policyname='miau_oauth_pilot_guard' and permissive='RESTRICTIVE' and cmd='ALL' and roles='{authenticated}'::name[] and qual like '%miau_oauth_private.app_allowed(''miauboxd''::text)%')
    or not exists(select 1 from pg_policies where schemaname='public' and tablename='miauboxd_social_profiles' and policyname='profiles_not_moderated' and permissive='RESTRICTIVE' and cmd='SELECT') then raise exception 'Owner or app-scope policy missing; abort'; end if;
  if p is null or not has_function_privilege('authenticated',p,'EXECUTE') or has_function_privilege('anon',p,'EXECUTE') or (select prosecdef from pg_proc where oid=p) or position('auth.uid()' in pg_get_functiondef(p))=0 or position('not p.moderated and not p.is_private' in pg_get_functiondef(p))=0 then raise exception 'Unexpected welcome RPC; abort'; end if;
  if position(marker in body)=0 then
    if exists(select 1 from unnest(array['/miauboxd_award_suggestions','/miauboxd_friendships','/rpc/miauboxd_welcome_suggestions']) r where position(quote_literal(r) in body)>0) then raise exception 'OAuth route already exists; review scope'; end if;
    execute replace(body,anchor,routes||anchor);
  elsif position(routes in body)=0 then raise exception 'OAuth route marker differs; review scope'; end if;
end $migration$;
notify pgrst,'reload schema';
commit;
