-- Add only the community feed route for the authenticated Miauboxd OAuth client.
-- Apply after batch_70_public_feed.sql. No grants or RLS changes; fails closed.
begin;
do $migration$
declare
  body text;
  anchor constant text := '  if not miau_oauth_private.app_allowed(''miauboxd'') or';
  marker constant text := '-- MIAUBOXD_PUBLIC_FEED_OAUTH_SCOPE_V1';
  routes constant text := $routes$
  -- MIAUBOXD_PUBLIC_FEED_OAUTH_SCOPE_V1
  if current_setting('request.method', true) = 'POST'
    and route = '/rpc/miauboxd_public_feed_v1'
    and miau_oauth_private.app_allowed('miauboxd') then
    return;
  end if;
$routes$;
  p regprocedure := to_regprocedure(
    'public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text)');
begin
  select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) into body;
  if p is null or (select prosecdef from pg_proc where oid=p)
    or not has_function_privilege('authenticated',p,'EXECUTE')
    or has_function_privilege('anon',p,'EXECUTE') then
    raise exception 'Public feed missing or with unexpected permissions; abort';
  end if;
  if position(routes in body)>0 then return; end if;
  if position(marker in body)>0
    or position('/rpc/miauboxd_public_feed_v1' in body)>0
    or position('-- MIAUBOXD_JUNTOS_OAUTH_SCOPE_V1' in body)=0
    or length(body)-length(replace(body,anchor,''))<>length(anchor) then
    raise exception 'Unexpected OAuth pre-request hook; abort';
  end if;
  execute replace(body,anchor,routes||anchor);
end $migration$;
notify pgrst,'reload schema';
commit;
