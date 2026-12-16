begin;
insert into public.miau_backups(user_id,app_id) values ('00000000-0000-0000-0000-000000000001','miauboxd'),('00000000-0000-0000-0000-000000000002','miauboxd');
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_credential_backups(payload) values('{"tmdb":"fake-key","steam_id":"fake-id"}');
update public.miauboxd_credential_backups set payload='{"tmdb":"new-fake-key"}' where revision=1;
do $t$ begin
 if (select revision from public.miauboxd_credential_backups)<>2 then raise exception 'Revision not advanced'; end if;
 begin
 update public.miauboxd_credential_backups set payload='{"miauboxd_cloud_session_v1":"forbidden"}';
 raise exception 'Unexpected secret accepted';
 exception when invalid_parameter_value then null; end;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_credential_backups) then raise exception 'Cross-account credentials visible'; end if;
 update public.miauboxd_credential_backups set payload='{}';
 if found then raise exception 'Cross-account update'; end if;
end $t$;
insert into public.miauboxd_credential_backups(payload) values('{"rawg":"another-fake-key"}');
reset role;
do $t$ begin
 if has_table_privilege('anon','public.miauboxd_credential_backups','SELECT') or has_column_privilege('authenticated','public.miauboxd_credential_backups','user_id','UPDATE') then raise exception 'Unsafe grants'; end if;
end $t$;
delete from public.miau_backups where user_id='00000000-0000-0000-0000-000000000001' and app_id='miauboxd';
do $t$ begin
 if (select count(*) from public.miauboxd_credential_backups)<>1 then raise exception 'Backup cascade failed'; end if;
end $t$;
rollback;
