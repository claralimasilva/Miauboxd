begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_reviews=true;
select public.miauboxd_social_sync_v5(
 '00000000-0000-0000-0000-000000000000',
 '10000000-0000-0000-0000-000000000001',now(),
 jsonb_build_array(jsonb_build_object(
 'work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,
 'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 '[]','[]');
insert into public.miauboxd_community_posts(id,work_key,kind,catalog_id,episode,body)
values
 ('20000000-0000-0000-0000-000000000001',repeat('a',64),0,'tmdb:tv:1',1,'Future event'),
 ('20000000-0000-0000-0000-000000000002',repeat('a',64),0,'tmdb:tv:1',1,'Normal comment');
do $t$ begin
 begin
   insert into public.miauboxd_community_spoiler_flags(post_id)
   values('20000000-0000-0000-0000-000000000001');
   raise exception 'Self report accepted';
 exception when insufficient_privilege then null; end;
 begin
   update public.miauboxd_community_posts set spoiler_reported=true;
   raise exception 'Direct spoiler update allowed';
 exception when insufficient_privilege then null; end;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
insert into public.miauboxd_community_spoiler_flags(post_id)
values('20000000-0000-0000-0000-000000000001');
do $t$ begin
 if (select count(*) from public.miauboxd_community_posts where spoiler_reported)<>1 then
   raise exception 'Flag must affect only its target'; end if;
 if not exists(select 1 from public.miauboxd_community_posts where spoiler_reported and body='Future event') then
   raise exception 'Flag must not delete the content'; end if;
 begin
   insert into public.miauboxd_community_spoiler_flags(post_id)
   values('20000000-0000-0000-0000-000000000001');
   raise exception 'Duplicate flag allowed';
 exception when unique_violation then null; end;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set is_private=true;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_community_posts) then
   raise exception 'Flag bypassed privacy'; end if;
 begin
   insert into public.miauboxd_community_spoiler_flags(post_id)
   values('20000000-0000-0000-0000-000000000002');
   raise exception 'Report against invisible post accepted';
 exception when insufficient_privilege then null; end;
end $t$;
rollback;
