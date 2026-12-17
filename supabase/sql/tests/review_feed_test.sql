begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_reviews=true;
select public.miauboxd_social_sync_v5(
 '00000000-0000-0000-0000-000000000000',
 '10000000-0000-0000-0000-000000000001',now(),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'status',2,'favorite',false,
 'title','Film','catalog_id','tmdb:movie:1','platform',0)),
 '[]',jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'catalog_id','tmdb:movie:1','episode',0,'rating',8,'review','Legacy review')));
insert into public.miauboxd_community_posts(id,work_key,kind,catalog_id,body)
values ('20000000-0000-0000-0000-000000000001',repeat('a',64),1,'tmdb:movie:1','Published review');
do $t$ begin
 if (select count(*) from public.miauboxd_social_feed_v2(true) where event_type in ('post','review'))<>2 then
   raise exception 'Own written reviews absent'; end if;
 if (select work->>'feed_rating' from public.miauboxd_social_feed_v2(true) where event_type='review')::numeric is distinct from 4::numeric then
   raise exception 'Rating missing from preview'; end if;
 if exists(select 1 from public.miauboxd_social_feed_v2(true) where body is not null) then
   raise exception 'Preview leaked review body'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
do $t$ begin
 if exists(select 1 from public.miauboxd_social_feed_v2(false)) then
   raise exception 'Non-followed user in feed'; end if;
end $t$;
insert into public.miauboxd_social_follows(followed_id) values ('00000000-0000-0000-0000-000000000001');
do $t$ begin
 if (select count(*) from public.miauboxd_social_feed_v2(false) where event_type in ('post','review'))<>2 then
   raise exception 'Followed reviews absent'; end if;
 if (select body from public.miauboxd_social_feed_v2(false,0,1,'20000000-0000-0000-0000-000000000001','post')) is distinct from 'Published review' then
   raise exception 'Explicit review reveal failed'; end if;
 if (select count(*) from public.miauboxd_social_feed_v2(false,0,1))<>1 then
   raise exception 'Pagination failed'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
reset role;
update public.miauboxd_social_reviews set review='' where user_id='00000000-0000-0000-0000-000000000001';
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if not exists(select 1 from public.miauboxd_social_feed_v2(false) where event_type='rating' and (work->>'feed_rating')::numeric=4 and body is null and not spoiler_reported) then
   raise exception 'Rating-only feed event missing'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set share_reviews=false;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_social_feed_v2(false) where event_type in ('post','review')) then
   raise exception 'Revoked review visible'; end if;
 if has_function_privilege('anon','public.miauboxd_social_feed_v2(boolean,integer,integer,uuid,text)','execute') then
   raise exception 'Anonymous feed allowed'; end if;
end $t$;
rollback;
