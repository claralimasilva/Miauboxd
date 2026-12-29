-- Candidate prelude. Existing postgres owner can use auth, but cannot grant
-- its schema to the dedicated monitor roles. These wrappers read only the
-- verified request's existing claims; no role, session or Auth data is changed.
begin;
create function miauboxd_private.monitor_uid()
returns uuid language sql stable security definer set search_path = ''
as $fn$ select auth.uid() $fn$;
create function miauboxd_private.monitor_jwt()
returns jsonb language sql stable security definer set search_path = ''
as $fn$ select auth.jwt() $fn$;
revoke all on function miauboxd_private.monitor_uid(), miauboxd_private.monitor_jwt()
 from public, anon, authenticated, service_role;
commit;
