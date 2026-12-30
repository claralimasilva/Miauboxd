-- Correct only the deployed parent-DML lock branch. The original native-add
-- migration remains immutable. No role, grant, gate, data or route is changed.
-- Apply only after explicit approval and exact hosted definition preflight.
begin;
set local lock_timeout='5s';
do $native_guard_fix$
declare
 guard_oid oid:=to_regprocedure('miau_oauth_private.pre_request()');
 body text:=pg_get_functiondef(guard_oid);
 expected_before constant text:='a52f4467a9a57e5fc65fa510999bb89a';
 expected_after constant text:='ef9b50c830e1df12b195fc781ff6530b';
 old_block constant text:=$old$ -- Lock before direct parent DML acquires a row lock, using the same owner fence.
 if route='/miau_backups' and current_setting('request.method',true) in ('POST','PATCH','PUT','DELETE')
   and auth.uid() is not null and miau_oauth_private.app_allowed('miauboxd') then
   perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,2587396104));
 end if;
$old$;
 new_block constant text:=$new$ -- Lock before direct parent DML acquires a row lock, using the same owner fence.
 -- Keep app_allowed inside route and owner branches: service/anonymous requests
 -- must not plan a function that their role intentionally cannot execute.
 if route='/miau_backups' and current_setting('request.method',true) in ('POST','PATCH','PUT','DELETE') then
   if auth.uid() is not null then
     if miau_oauth_private.app_allowed('miauboxd') then
       perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,2587396104));
     end if;
   end if;
 end if;
$new$;
 old_acl text;
 old_owner oid;
begin
 if md5(body) is distinct from expected_before
  or (length(body)-length(replace(body,old_block,''))) is distinct from length(old_block)
 then raise exception 'Unexpected native guard definition; no change'; end if;
 if md5(replace(body,old_block,new_block)) is distinct from expected_after
 then raise exception 'Unexpected predicted native guard definition; no change'; end if;
 if has_function_privilege('service_role','miau_oauth_private.app_allowed(text)','EXECUTE')
   or has_function_privilege('anon','miau_oauth_private.app_allowed(text)','EXECUTE')
   or not has_function_privilege('authenticated','miau_oauth_private.app_allowed(text)','EXECUTE')
 then raise exception 'Unexpected app_allowed privilege; no change'; end if;
 select proacl::text,proowner into old_acl,old_owner from pg_proc where oid=guard_oid;
 execute replace(body,old_block,new_block);
 if md5(pg_get_functiondef(guard_oid)) is distinct from expected_after
   or not exists(select 1 from pg_proc where oid=guard_oid and proowner=old_owner
       and proacl::text is not distinct from old_acl)
   or has_function_privilege('service_role','miau_oauth_private.app_allowed(text)','EXECUTE')
   or has_function_privilege('anon','miau_oauth_private.app_allowed(text)','EXECUTE')
   or not has_function_privilege('authenticated','miau_oauth_private.app_allowed(text)','EXECUTE')
 then raise exception 'Native guard postflight mismatch; transaction aborted'; end if;
end
$native_guard_fix$;
commit;
