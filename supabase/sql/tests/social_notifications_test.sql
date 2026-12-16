begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_reviews=true,notify_social=true;
select public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000','10000000-0000-0000-0000-000000000001',now(),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'status',2,'favorite',false,'title','Film','catalog_id','tmdb:movie:1','platform',0)),
 '[]',jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'catalog_id','tmdb:movie:1','episode',0,'rating',9,'review','Great')));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
update public.miauboxd_social_profiles set is_private=false,notify_social=true;
insert into public.miauboxd_social_follows(followed_id) values('00000000-0000-0000-0000-000000000001');
do $t$
declare root uuid:=(select id from public.miauboxd_social_reviews);
begin
 perform public.miauboxd_social_set_review_like(root,root,null,true);
 perform public.miauboxd_social_set_review_like(root,root,null,true);
 perform public.miauboxd_social_send_review_reply('20000000-0000-0000-0000-000000000001',root,'00000000-0000-0000-0000-000000000001','Agree @alpha');
 if exists(select 1 from public.miauboxd_social_notifications) then raise exception 'Other inbox visible'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $t$
begin
 if (select count(*) from public.miauboxd_social_notifications)<>3 then raise exception 'Incorrect notice count'; end if;
 perform public.miauboxd_social_mark_notices_read();
 if exists(select 1 from public.miauboxd_social_notifications where not seen) then raise exception 'Mark read failed'; end if;
 update public.miauboxd_social_profiles set share_reviews=false;
 if exists(select 1 from public.miauboxd_social_notifications where kind>2) then raise exception 'Revoked thread notice visible'; end if;
 update public.miauboxd_social_profiles set notify_social=false;
 if exists(select 1 from public.miauboxd_social_notifications) then raise exception 'Opt-out failed'; end if;
end $t$;
rollback;
