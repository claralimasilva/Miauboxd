begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
update public.miauboxd_social_profiles set is_private=false;
insert into public.miauboxd_social_follows(followed_id) values('00000000-0000-0000-0000-000000000001');
select public.miauboxd_social_report(4::smallint,'00000000-0000-0000-0000-000000000001',0::smallint);
select set_config('miauboxd.test_report',(select id::text from public.miauboxd_social_reports),true);
reset role;
select miauboxd_private.resolve_report(current_setting('miauboxd.test_report')::uuid,true);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_social_counts('00000000-0000-0000-0000-000000000001')) then raise exception 'Moderated profile counts leaked'; end if;
 if (select following from public.miauboxd_social_counts(auth.uid()))<>0 then raise exception 'Moderated peer counted'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
delete from public.miauboxd_social_profiles where user_id=auth.uid();
insert into public.miauboxd_social_profiles(username,display_name) values('alpha_new','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true;
do $t$ begin
 if not (select moderated from public.miauboxd_social_profiles where user_id=auth.uid()) then raise exception 'Moderation bypassed by recreation'; end if;
 begin
 perform public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000','10000000-0000-0000-0000-000000000001',now(),'[]','[]','[]');
 raise exception 'Moderated profile can publish';
 exception when insufficient_privilege then null; end;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_social_profiles where username='alpha_new') then raise exception 'Recreated profile visible'; end if;
end $t$;
reset role;
delete from auth.users where id='00000000-0000-0000-0000-000000000001';
do $t$ begin
 if exists(select 1 from miauboxd_private.moderated_accounts where user_id='00000000-0000-0000-0000-000000000001') then raise exception 'Moderation retained after account deletion'; end if;
 if has_table_privilege('anon','miauboxd_private.moderated_accounts','SELECT') or has_table_privilege('authenticated','miauboxd_private.moderated_accounts','UPDATE') then raise exception 'Moderation grants unsafe'; end if;
end $t$;
rollback;
