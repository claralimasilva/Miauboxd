begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false, share_library=true, share_activity=true;
select public.miauboxd_social_sync_library(jsonb_build_array(jsonb_build_object(
 'work_key',repeat('a',64),'kind',0,'status',0,'favorite',false,
 'title','Series','catalog_id','tmdb:tv:123','platform',0)));
do $test$
begin
 if exists(select 1 from public.miauboxd_social_activity) then raise exception 'Retroactive activity'; end if;
end $test$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
insert into public.miauboxd_social_follows(followed_id) values('00000000-0000-0000-0000-000000000001');
do $test$
begin
 if (select count(*) from public.miauboxd_social_works) <> 1 then raise exception 'Library invisible'; end if;
 if (select (followers, following) from public.miauboxd_social_counts('00000000-0000-0000-0000-000000000001')) is distinct from row(1::bigint,0::bigint) then raise exception 'Wrong target counts'; end if;
 if (select (followers, following) from public.miauboxd_social_counts(auth.uid())) is distinct from row(0::bigint,1::bigint) then raise exception 'Wrong follower counts'; end if;
 update public.miauboxd_social_works set title='forged';
 if exists(select 1 from public.miauboxd_social_works where title='forged') then raise exception 'Other user mutation'; end if;
end $test$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.miauboxd_social_sync_library(jsonb_build_array(jsonb_build_object(
 'work_key',repeat('a',64),'kind',0,'status',1,'favorite',true,
 'title','Series','catalog_id','tmdb:tv:123','platform',0)));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $test$
begin
 if (select count(*) from public.miauboxd_social_activity) <> 1 then raise exception 'Missing status activity'; end if;
end $test$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_hidden_works(work_key) values(repeat('a',64));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $test$
begin
 if exists(select 1 from public.miauboxd_social_works) or exists(select 1 from public.miauboxd_social_activity) then raise exception 'Hidden content leaked'; end if;
end $test$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
delete from public.miauboxd_social_hidden_works where work_key=repeat('a',64);
do $test$
begin
 if exists(select 1 from public.miauboxd_social_works) then raise exception 'Unhide restored stale row'; end if;
end $test$;
select public.miauboxd_social_sync_library(jsonb_build_array(jsonb_build_object(
 'work_key',repeat('a',64),'kind',0,'status',1,'favorite',true,
 'title','Series','catalog_id','tmdb:tv:123','platform',0)));
do $test$
begin
 if (select sum(total) from public.miauboxd_social_library_summary(auth.uid())) <> 1 then raise exception 'Incorrect summary'; end if;
end $test$;
update public.miauboxd_social_profiles set share_library=false;
do $test$
begin
 if exists(select 1 from public.miauboxd_social_works) then raise exception 'Disabled projection retained'; end if;
end $test$;
rollback;
