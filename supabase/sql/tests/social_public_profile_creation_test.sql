begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable,share_library,share_progress,share_reviews,share_activity,notify_social)
values('public_miau','Public',false,true,true,true,true,true,true);
do $t$ begin
 if not exists(select 1 from public.miauboxd_social_profiles where user_id=auth.uid()
   and not is_private and discoverable and share_library and share_progress and share_reviews and share_activity and notify_social)
 then raise exception 'New public profile preferences not persisted'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('legacy_miau','Legacy');
do $t$ begin
 if not exists(select 1 from public.miauboxd_social_profiles where user_id=auth.uid()
   and is_private and not share_library and not notify_social)
 then raise exception 'Legacy privacy defaults changed'; end if;
 if not exists(select 1 from public.miauboxd_social_profiles where username='public_miau')
 then raise exception 'Public profile is not discoverable'; end if;
end $t$;
insert into public.miauboxd_social_follows(followed_id) values('00000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $t$ begin
 if not exists(select 1 from public.miauboxd_social_notifications where actor='00000000-0000-0000-0000-000000000002')
 then raise exception 'New public profile did not receive follow notification'; end if;
 if (select following from public.miauboxd_social_counts(auth.uid()))<>0 then raise exception 'Unexpected reciprocal follow'; end if;
end $t$;
rollback;
