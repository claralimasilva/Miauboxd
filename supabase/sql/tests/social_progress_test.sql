begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_activity=true,share_progress=true;
select public.miauboxd_social_sync_v2(
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'watched',3,'total',10,'episode',3,'event_at',now())));
do $t$ begin
 if exists(select 1 from public.miauboxd_social_activity) then raise exception 'Historical event leaked'; end if;
end $t$;
select public.miauboxd_social_sync_v2(
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'watched',4,'total',10,'episode',4,'event_at',now())));
do $t$ begin
 if (select episode from public.miauboxd_social_activity) is distinct from 4 then raise exception 'Episode event missing'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
insert into public.miauboxd_social_follows(followed_id) values('00000000-0000-0000-0000-000000000001');
do $t$ begin
 if (select watched from public.miauboxd_social_progress) is distinct from 4 then raise exception 'Progress missing'; end if;
 if (select episode from public.miauboxd_social_activity) is distinct from 4 then raise exception 'Feed missing'; end if;
 delete from public.miauboxd_social_activity;
 if not exists(select 1 from public.miauboxd_social_activity) then raise exception 'Other user deleted event'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
delete from public.miauboxd_social_activity where work_key=repeat('a',64);
select public.miauboxd_social_sync_v2(
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'watched',4,'total',10,'episode',4,'event_at',now())));
do $t$ begin
 if exists(select 1 from public.miauboxd_social_activity) then raise exception 'Retry restored deleted event'; end if;
end $t$;
update public.miauboxd_social_profiles set share_progress=false;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_social_progress) then raise exception 'Progress leaked after revocation'; end if;
end $t$;
rollback;
