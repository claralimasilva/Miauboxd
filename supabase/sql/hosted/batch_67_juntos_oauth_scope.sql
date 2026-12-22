-- Add only the authenticated Miauboxd OAuth Juntos routes. No grants/RLS changes.
-- Preserve current guard and fail closed if its expected scope anchor changed.
do $migration$
declare
  guard_definition text;
  anchor constant text := $anchor$  -- MIAUBOXD_FRIEND_ACTIVITY_OAUTH_SCOPE_V1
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
$anchor$;
  replacement constant text := $replacement$  -- MIAUBOXD_FRIEND_ACTIVITY_OAUTH_SCOPE_V1
  if (
    (route = '/miauboxd_android_push_devices' and current_setting('request.method', true) in ('POST','DELETE'))
    or (current_setting('request.method', true) = 'POST' and route in (
      '/rpc/miauboxd_friendship_status',
      '/rpc/miauboxd_friendship_change',
      '/rpc/miauboxd_my_friends',
      '/rpc/miauboxd_friendship_inbox',
      '/rpc/miauboxd_friend_feed_v1',
      '/rpc/miauboxd_social_feed_v2',
      -- MIAUBOXD_JUNTOS_OAUTH_SCOPE_V1
      '/rpc/miauboxd_friends_work_list',
      '/rpc/miauboxd_friends_work_invited',
      '/rpc/miauboxd_friends_work_invite',
      '/rpc/miauboxd_friends_work_respond',
      '/rpc/miauboxd_friends_work_progress',
      '/rpc/miauboxd_friends_work_auto_progress'
    ))
  ) and miau_oauth_private.app_allowed('miauboxd') then
$replacement$;
begin
  select pg_catalog.pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure)
    into guard_definition;
  if pg_catalog.strpos(guard_definition,replacement)>0 then return; end if;
  if pg_catalog.strpos(guard_definition,'MIAUBOXD_FRIEND_ACTIVITY_OAUTH_SCOPE_V1')=0
     or pg_catalog.strpos(guard_definition,'MIAUBOXD_JUNTOS_OAUTH_SCOPE_V1')>0
     or (pg_catalog.length(guard_definition)-pg_catalog.length(pg_catalog.replace(guard_definition,anchor,''))) <> pg_catalog.length(anchor) then
    raise exception 'Unexpected OAuth guard; review Juntos scope migration';
  end if;
  execute pg_catalog.replace(guard_definition, anchor, replacement);
end
$migration$;
