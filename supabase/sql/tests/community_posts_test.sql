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

-- A rating is not required; multiple posts for the same episode are allowed.
insert into public.miauboxd_community_posts(id,work_key,kind,catalog_id,episode,body)
values
 ('20000000-0000-0000-0000-000000000001',repeat('a',64),0,'tmdb:tv:1',1,'First'),
 ('20000000-0000-0000-0000-000000000002',repeat('a',64),0,'tmdb:tv:1',1,'Second');
do $t$ begin
 if (select count(*) from public.miauboxd_community_posts)<>2 then
   raise exception 'Multiple posts not supported'; end if;
 if (select rating_count from public.miauboxd_social_review_summary(0::smallint,'tmdb:tv:1',1))<>0 then
   raise exception 'Posts affected rating average'; end if;
 begin
   insert into public.miauboxd_community_posts(work_key,kind,catalog_id,body)
   values(repeat('a',64),0,'tmdb:tv:999','Wrong work');
   raise exception 'Mismatched catalog accepted';
 exception when insufficient_privilege then null; end;
 begin
   update public.miauboxd_community_posts set author_id='00000000-0000-0000-0000-000000000002';
   raise exception 'Author reassignment allowed';
 exception when insufficient_privilege then null; end;
end $t$;

update public.miauboxd_community_posts set body='First edited'
where id='20000000-0000-0000-0000-000000000001';
do $t$ begin
 if not exists(select 1 from public.miauboxd_community_posts where body='First edited' and edited_at is not null) then
   raise exception 'Edit timestamp missing'; end if;
end $t$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
do $t$ begin
 if (select count(*) from public.miauboxd_community_posts)<>2 then
   raise exception 'Public posts invisible'; end if;
 if (select count(*) from public.miauboxd_community_posts cp
     join public.miauboxd_social_profiles p on p.user_id=cp.author_id
     where p.username='alpha' and cp.kind=0 and cp.catalog_id='tmdb:tv:1' and cp.episode=1)<>2 then
   raise exception 'Explicit author join hid visible posts'; end if;
 update public.miauboxd_community_posts set body='Tampered';
 if found then raise exception 'Foreign post editable'; end if;
 delete from public.miauboxd_community_posts;
 if found then raise exception 'Foreign post deletable'; end if;
end $t$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set is_private=true;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_community_posts) then
   raise exception 'Private posts leaked'; end if;
 if exists(select 1 from public.miauboxd_community_posts cp
     join public.miauboxd_social_profiles p on p.user_id=cp.author_id) then
   raise exception 'Explicit author join leaked private posts'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set is_private=false,share_reviews=false;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_community_posts) then
   raise exception 'Revoked posts leaked'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
delete from public.miauboxd_community_posts;
do $t$ begin
 if exists(select 1 from public.miauboxd_community_posts) then
   raise exception 'Owner cannot delete withdrawn posts'; end if;
 if has_table_privilege('anon','public.miauboxd_community_posts','SELECT') then
   raise exception 'Anonymous read allowed'; end if;
end $t$;
rollback;
