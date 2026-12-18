begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha_reply','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_reviews=true;
select public.miauboxd_social_sync_v5(
 '00000000-0000-0000-0000-000000000000',
 '10000000-0000-0000-0000-000000000001',now(),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 '[]','[]');
insert into public.miauboxd_community_posts(id,work_key,kind,catalog_id,episode,body)
values('20000000-0000-0000-0000-000000000001',repeat('a',64),0,'tmdb:tv:1',1,'Post');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta_reply','Beta');
update public.miauboxd_social_profiles set is_private=false;
insert into public.miauboxd_community_replies(id,post_id,body)
values('30000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','First'),
      ('30000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001','Second');
do $t$
declare root constant uuid:='20000000-0000-0000-0000-000000000001';
 first_reply constant uuid:='30000000-0000-0000-0000-000000000001';
 second_reply constant uuid:='30000000-0000-0000-0000-000000000002';
begin
 if not exists(select 1 from public.miauboxd_community_set_reply_like(root,first_reply,true) where total=1 and liked)
 then raise exception 'Like not confirmed'; end if;
 if not exists(select 1 from public.miauboxd_community_set_reply_like(root,first_reply,true) where total=1 and liked)
 then raise exception 'Duplicate like'; end if;
 if not exists(select 1 from public.miauboxd_community_reply_reactions(root,array[first_reply,second_reply]) where target_id=second_reply and total=0 and not liked)
 then raise exception 'Sibling reaction changed'; end if;
 if not exists(select 1 from public.miauboxd_community_interaction_summary(array[root]) where likes=0 and replies=2)
 then raise exception 'Root reaction changed'; end if;
 if exists(select 1 from public.miauboxd_community_reply_reactions(root,array_fill(first_reply,array[21])))
 then raise exception 'Unbounded reaction query'; end if;
 if not exists(select 1 from public.miauboxd_community_set_reply_like(root,first_reply,false) where total=0 and not liked)
 then raise exception 'Unlike not confirmed'; end if;
 perform public.miauboxd_community_set_reply_like(root,first_reply,true);
 begin
  perform public.miauboxd_community_set_reply_like(second_reply,first_reply,true);
  raise exception 'Wrong root accepted';
 exception when insufficient_privilege then null; end;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $t$ begin
 if not exists(select 1 from public.miauboxd_community_reply_reactions('20000000-0000-0000-0000-000000000001',array['30000000-0000-0000-0000-000000000001'::uuid]) where total=1 and not liked)
 then raise exception 'Viewer-specific reaction incorrect'; end if;
 delete from public.miauboxd_community_reply_likes;
 if found then raise exception 'Other actor reaction deleted'; end if;
end $t$;
update public.miauboxd_community_posts set is_private=true;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_community_reply_reactions('20000000-0000-0000-0000-000000000001',array['30000000-0000-0000-0000-000000000001'::uuid]))
 then raise exception 'Private reaction leaked'; end if;
 begin
  perform public.miauboxd_community_set_reply_like('20000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000001',true);
  raise exception 'Private reply accepted';
 exception when insufficient_privilege then null; end;
end $t$;
reset role;
delete from public.miauboxd_community_posts where id='20000000-0000-0000-0000-000000000001';
do $t$ begin
 if exists(select 1 from public.miauboxd_community_reply_likes) then raise exception 'Orphaned reaction'; end if;
 if has_function_privilege('anon','public.miauboxd_community_reply_reactions(uuid,uuid[])','execute')
 then raise exception 'Anonymous access'; end if;
end $t$;
rollback;
