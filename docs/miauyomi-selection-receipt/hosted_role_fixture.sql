-- Synthetic permissions only. Run after the base fixture and before its first
-- candidate, with the disposable fixture's superuser. Subsequent DDL runs
-- as a non-superuser with the observed hosted privileges.
create role fixture_auth_admin nologin noinherit nosuperuser nocreaterole nobypassrls;
create role fixture_host_postgres nologin noinherit nosuperuser createrole nobypassrls;
alter schema auth owner to fixture_auth_admin;
alter table auth.users owner to fixture_auth_admin;
alter table auth.oauth_clients owner to fixture_auth_admin;
alter table auth.sessions owner to fixture_auth_admin;
alter table auth.oauth_consents owner to fixture_auth_admin;
alter function auth.uid() owner to fixture_auth_admin;
alter function auth.jwt() owner to fixture_auth_admin;
grant usage on schema auth to fixture_host_postgres;
grant references (id) on auth.users to fixture_host_postgres;
grant select on auth.sessions, auth.oauth_consents to fixture_host_postgres;

-- Existing hosted objects are owned by postgres; the fixture creates them
-- before switching effective user. No auth schema grant goes to monitor roles.
alter schema public owner to fixture_host_postgres;
alter schema miauboxd_private owner to fixture_host_postgres;
alter schema miau_oauth_private owner to fixture_host_postgres;
alter table public.miau_backups owner to fixture_host_postgres;
alter table miauboxd_private.backup_books owner to fixture_host_postgres;
alter table miau_oauth_private.clients owner to fixture_host_postgres;
alter function miau_oauth_private.app_allowed(text) owner to fixture_host_postgres;
alter function miau_oauth_private.pre_request() owner to fixture_host_postgres;
alter function miauboxd_private.books_client() owner to fixture_host_postgres;
alter function public.miauboxd_books_backup_fetch() owner to fixture_host_postgres;

set role fixture_host_postgres;
do $check$
begin
 if current_setting('createrole_self_grant') <> ''
 or not (select rolcreaterole and not rolsuper from pg_roles where rolname=current_user)
 or not has_schema_privilege(current_user,'auth','USAGE')
 or has_schema_privilege(current_user,'auth','USAGE WITH GRANT OPTION')
 or not has_column_privilege(current_user,'auth.users','id','REFERENCES')
 or not has_function_privilege(current_user,'auth.uid()','EXECUTE')
 or not has_function_privilege(current_user,'auth.jwt()','EXECUTE')
 then raise exception 'Fixture does not reproduce hosted role privileges'; end if;
end
$check$;
