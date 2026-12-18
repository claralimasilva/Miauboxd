begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_reviews=true;
select public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000','10000000-0000-0000-0000-000000000001',now(),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'status',2,'favorite',false,'title','Film','catalog_id','tmdb:movie:1','platform',0)),
 '[]',jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'catalog_id','tmdb:movie:1','episode',0,'rating',9,'review','Great')));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
update public.miauboxd_social_profiles set is_private=false;
do $t$
declare root uuid:=(select id from public.miauboxd_social_reviews);
  reply uuid:='20000000-0000-0000-0000-000000000001';
begin
 perform public.miauboxd_social_set_review_like(root,root,null,true);
 perform public.miauboxd_social_set_review_like(root,root,null,true);
 if (select total from public.miauboxd_social_review_reactions(root,array[root]))<>1 then raise exception 'Duplicate like'; end if;
 perform public.miauboxd_social_send_review_reply(reply,root,'00000000-0000-0000-0000-000000000001','Agree');
 perform public.miauboxd_social_send_review_reply(reply,root,'00000000-0000-0000-0000-000000000001','Agree');
 if (select count(*) from public.miauboxd_social_replies)<>1 then raise exception 'Duplicate reply'; end if;
 if not exists(select 1 from public.miauboxd_social_review_interaction_summary(array[root]) where review_id=root and likes=1 and liked and replies=1) then raise exception 'Incorrect summary'; end if;
 if not exists(select 1 from public.miauboxd_social_review_interaction_summary_v2(array[root])
   where review_id=root and replies=1 and preview->>'body'='Agree'
   and preview->'author'->>'username'='beta') then raise exception 'Incorrect reply preview'; end if;
 if exists(select 1 from public.miauboxd_social_review_interaction_summary_v2(array_fill(root,array[22]))) then raise exception 'Unbounded preview'; end if;
 perform public.miauboxd_social_set_review_like(root,reply,reply,true);
 if (select total from public.miauboxd_social_review_reactions(root,array[reply]))<>1 then raise exception 'Reply like missing'; end if;
 perform public.miauboxd_social_set_review_like(root,root,null,false);
 if exists(select 1 from public.miauboxd_social_review_reactions(root,array[root])) then raise exception 'Unlike failed'; end if;
 if not exists(select 1 from public.miauboxd_social_review_interaction_summary(array[root]) where likes=0 and not liked and replies=1) then raise exception 'Incorrect zero like count'; end if;
 if exists(select 1 from public.miauboxd_social_review_interaction_summary(array_fill(root,array[22]))) then raise exception 'Unbounded summary'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_replies set body='forged';
do $t$ begin
 if exists(select 1 from public.miauboxd_social_replies where body='forged') then raise exception 'Other author edited'; end if;
end $t$;
insert into public.miauboxd_social_blocks(blocked_id) values('00000000-0000-0000-0000-000000000002');
do $t$ begin
 if exists(select 1 from public.miauboxd_social_replies) or exists(select 1 from public.miauboxd_social_review_likes) then raise exception 'Blocked interaction leaked'; end if;
 if exists(select 1 from public.miauboxd_social_review_interaction_summary_v2(array(select id from public.miauboxd_social_reviews)) where preview is not null) then raise exception 'Blocked preview leaked'; end if;
end $t$;
update public.miauboxd_social_profiles set share_reviews=false;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_social_replies) or exists(select 1 from public.miauboxd_social_review_likes) then raise exception 'Revoked thread leaked'; end if;
 if has_function_privilege('anon','public.miauboxd_social_review_interaction_summary_v2(uuid[])','execute') then raise exception 'Anonymous preview exposed'; end if;
 if exists(select 1 from public.miauboxd_social_review_interaction_summary_v2(array(select id from public.miauboxd_social_reviews))) then raise exception 'Revoked preview leaked'; end if;
 if has_function_privilege('anon','public.miauboxd_social_review_interaction_summary(uuid[])','execute') then raise exception 'Anonymous summary exposed'; end if;
 if exists(select 1 from public.miauboxd_social_review_interaction_summary(array(select id from public.miauboxd_social_reviews))) then raise exception 'Revoked summary leaked'; end if;
end $t$;
rollback;
