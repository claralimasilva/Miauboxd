begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_reviews=true,notify_social=true;
select public.miauboxd_social_sync_v5(
 '00000000-0000-0000-0000-000000000000',
 '10000000-0000-0000-0000-000000000001',now(),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 '[]','[]');
insert into public.miauboxd_community_posts(id,work_key,kind,catalog_id,episode,body)
values('20000000-0000-0000-0000-000000000001',repeat('a',64),0,'tmdb:tv:1',1,'First');
insert into public.miauboxd_community_posts(id,work_key,kind,catalog_id,episode,body,is_episode_comment)
values('20000000-0000-0000-0000-000000000002',repeat('a',64),0,'tmdb:tv:1',1,'Quick reaction',true);
do $t$ begin
 if (select count(*) from public.miauboxd_community_posts where episode=1 and is_episode_comment)<>1
 or (select count(*) from public.miauboxd_community_posts where episode=1 and not is_episode_comment)<>1 then
 raise exception 'Comments and publications must be distinct'; end if;
 begin
 update public.miauboxd_community_posts set body=repeat('a',501) where is_episode_comment;
 raise exception 'Oversized comment accepted';
 exception when check_violation then null; end;
 begin
 insert into public.miauboxd_community_posts(id,work_key,kind,catalog_id,episode,body,is_episode_comment)
 values('20000000-0000-0000-0000-000000000003',repeat('a',64),0,'tmdb:tv:1',0,'Wrong scope',true);
 raise exception 'Work-level quick comment accepted';
 exception when check_violation then null; end;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
update public.miauboxd_social_profiles set is_private=false;
insert into public.miauboxd_community_likes(post_id) values('20000000-0000-0000-0000-000000000001');
insert into public.miauboxd_community_replies(id,post_id,body)
values('30000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','Reply');
update public.miauboxd_community_replies set body='Edited reply';
do $t$ begin
 if not exists(select 1 from public.miauboxd_community_replies where body='Edited reply' and edited_at is not null) then raise exception 'Reply edit failed'; end if;
 if not exists(select 1 from public.miauboxd_community_interaction_summary(array['20000000-0000-0000-0000-000000000001'::uuid]) where likes=1 and liked and replies=1) then raise exception 'Incorrect counts'; end if;
 update public.miauboxd_community_posts set body='Tampered';
 if found then raise exception 'Foreign post editable'; end if;
 begin
 insert into public.miauboxd_community_likes(post_id) values('20000000-0000-0000-0000-000000000001');
 raise exception 'Duplicate like allowed';
 exception when unique_violation then null; end;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $t$ begin
 if (select count(*) from public.miauboxd_social_notifications where post_id='20000000-0000-0000-0000-000000000001' and kind in (3,4))<>2 then raise exception 'Missing canonical post notices'; end if;
end $t$;
update public.miauboxd_community_posts set body='Edited post';
do $t$ begin
 if not exists(select 1 from public.miauboxd_community_interaction_summary(array['20000000-0000-0000-0000-000000000001'::uuid]) where likes=1 and not liked and replies=1) then raise exception 'Edit lost interactions'; end if;
 update public.miauboxd_community_replies set body='Tampered';
 if found then raise exception 'Foreign reply editable'; end if;
 delete from public.miauboxd_community_replies;
 if found then raise exception 'Foreign reply deletable'; end if;
end $t$;
-- A private post does not change the author's profile or ratings.
update public.miauboxd_community_posts set is_private=true;
do $t$ begin
 if not exists(select 1 from public.miauboxd_community_posts where is_private) then raise exception 'Owner cannot see private post'; end if;
 if exists(select 1 from public.miauboxd_social_notifications where post_id is not null) then raise exception 'Private post notices exposed'; end if;
end $t$;
reset role;
do $t$ begin
 if miauboxd_private.community_notice_visible('20000000-0000-0000-0000-000000000001',null,'00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002') then raise exception 'Private root eligible for push'; end if;
end $t$;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_community_posts) then raise exception 'Private post leaked'; end if;
 if exists(select 1 from public.miauboxd_community_replies) or exists(select 1 from public.miauboxd_community_likes) then raise exception 'Private post interactions leaked'; end if;
 if exists(select 1 from public.miauboxd_community_interaction_summary(array['20000000-0000-0000-0000-000000000001'::uuid])) then raise exception 'Private counts exposed'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_community_posts set is_private=false;
update public.miauboxd_social_profiles set is_private=true;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_community_replies) or exists(select 1 from public.miauboxd_community_likes) then raise exception 'Private interactions leaked'; end if;
 if exists(select 1 from public.miauboxd_community_interaction_summary(array['20000000-0000-0000-0000-000000000001'::uuid])) then raise exception 'Private counts leaked'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
delete from public.miauboxd_community_posts;
reset role;
do $t$ begin
 if exists(select 1 from public.miauboxd_community_replies) or exists(select 1 from public.miauboxd_community_likes) then raise exception 'Orphaned interactions'; end if;
 if exists(select 1 from public.miauboxd_social_notifications where post_id is not null) then raise exception 'Orphaned notices'; end if;
end $t$;
rollback;
