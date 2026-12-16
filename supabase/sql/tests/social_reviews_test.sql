begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,discoverable=true,share_library=true,share_reviews=true;
do $t$
declare payload jsonb:=jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0));
 reviews jsonb:=jsonb_build_array(
 jsonb_build_object('work_key',repeat('a',64),'kind',0,'catalog_id','tmdb:tv:1','episode',0,'rating',9,'review','Great'),
 jsonb_build_object('work_key',repeat('a',64),'kind',0,'catalog_id','tmdb:tv:1','episode',1,'rating',null,'review','Comment only','emotion',1));
begin
 perform public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000','10000000-0000-0000-0000-000000000001',now(),payload,'[]',reviews);
 if (select average_rating from public.miauboxd_social_review_summary(0::smallint,'tmdb:tv:1',0)) is distinct from 4.5 then raise exception 'Half star lost'; end if;
 if (select rating_count from public.miauboxd_social_review_summary(0::smallint,'tmdb:tv:1',1))<>0 then raise exception 'Missing rating counted'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
do $t$ begin
 if (select count(*) from public.miauboxd_social_reviews)<>2 then raise exception 'Public reviews invisible'; end if;
 begin
 update public.miauboxd_social_reviews set rating=10;
 raise exception 'Direct update allowed';
 exception when insufficient_privilege then null;
 end;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set share_reviews=false;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_social_reviews) then raise exception 'Revoked review visible'; end if;
 if (select rating_count from public.miauboxd_social_review_summary(0::smallint,'tmdb:tv:1',0))<>0 then raise exception 'Revoked rating counted'; end if;
end $t$;
rollback;
