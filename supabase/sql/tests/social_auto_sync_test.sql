begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('legacy','Legacy');
do $t$ begin
 if (select auto_sync_social from public.miauboxd_social_profiles where user_id=auth.uid()) is not null then
   raise exception 'Legacy profile consent inferred'; end if;
end $t$;
update public.miauboxd_social_profiles set auto_sync_social=true where user_id=auth.uid();
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable,share_library,share_progress,share_reviews,share_activity,auto_sync_social)
values('newuser','New',false,true,true,true,true,true,true);
update public.miauboxd_social_profiles set auto_sync_social=false where user_id='00000000-0000-0000-0000-000000000001';
do $t$ begin
 if (select auto_sync_social from public.miauboxd_social_profiles where user_id=auth.uid()) is distinct from true then
   raise exception 'New profile opt-in not saved'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $t$ begin
 if (select auto_sync_social from public.miauboxd_social_profiles where user_id=auth.uid()) is distinct from true then
   raise exception 'Other account changed consent'; end if;
 if (select is_private from public.miauboxd_social_profiles where user_id=auth.uid()) is distinct from true then
   raise exception 'Legacy privacy changed'; end if;
end $t$;
rollback;
