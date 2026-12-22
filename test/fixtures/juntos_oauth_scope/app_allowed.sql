CREATE OR REPLACE FUNCTION miau_oauth_private.app_allowed(required_app text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case
    when (select auth.jwt()->>'client_id') is null then true
    else exists (
      select 1
      from miau_oauth_private.clients c
      join auth.sessions s on s.oauth_client_id = c.client_id
      join auth.oauth_consents g on g.client_id = c.client_id and g.user_id = s.user_id
      where c.enabled and c.app_id = required_app
        and c.client_id::text = (select auth.jwt()->>'client_id')
        and s.id::text = (select auth.jwt()->>'session_id')
        and s.user_id = (select auth.uid())
        and (s.not_after is null or s.not_after > now())
        and g.revoked_at is null
    )
  end
$function$
