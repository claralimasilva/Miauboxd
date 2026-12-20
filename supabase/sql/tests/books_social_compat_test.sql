-- Exercise the same social RPCs used by the new and legacy APKs.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
insert into public.miauboxd_social_profiles(username,display_name) values('compat_alpha','Compatible author');
update public.miauboxd_social_profiles
set is_private=false,share_library=true,share_activity=true,share_progress=true,share_reviews=true;

do $test$
declare
  k text:=repeat('a',64);
  film jsonb:=jsonb_build_object('work_key',repeat('b',64),'kind',1,'status',1,'favorite',false,'title','Old film','catalog_id','film:1','platform',0);
  book jsonb:=jsonb_build_object('work_key',k,'kind',4,'status',1,'favorite',false,'title','New book','catalog_id','isbn:9780140449136','platform',0);
  review_payload jsonb:=jsonb_build_array(jsonb_build_object('work_key',k,'kind',4,'catalog_id','isbn:9780140449136','episode',0,'rating',9,'review','Saved by current app'));
  r1 uuid:='44000000-0000-0000-0000-000000000001';
  r2 uuid:='44000000-0000-0000-0000-000000000002';
  r3 uuid:='44000000-0000-0000-0000-000000000003';
  r4 uuid:='44000000-0000-0000-0000-000000000004';
  ok jsonb;
  owner_id constant uuid:='00000000-0000-0000-0000-000000000001';
  stranger constant uuid:='00000000-0000-0000-0000-000000000002';
begin
  ok:=public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000',r1,now()-interval '3 seconds',jsonb_build_array(film,book),'[]',review_payload);
  if (ok->>'applied')::boolean is distinct from true then raise exception 'Current publication rejected'; end if;
  book:=book||'{"status":2}';
  ok:=public.miauboxd_social_sync_v5(r1,r2,now()-interval '2 seconds',jsonb_build_array(film,book),'[]',review_payload);
  if (ok->>'applied')::boolean is distinct from true then raise exception 'Current activity rejected'; end if;
  if not exists(select from public.miauboxd_social_feed_v2(true) f where f.work->>'kind'='4') then
    raise exception 'Current feed does not expose eligible book';
  end if;
  insert into public.miauboxd_community_posts(work_key,kind,catalog_id,body) values(k,4,'isbn:9780140449136','Fictional book post');
  perform set_config('request.headers','{"x-client-info":"legacy-client"}',true);
  if exists(select from public.miauboxd_social_works where kind=4)
     or exists(select from public.miauboxd_social_library_summary(auth.uid()) where kind=4)
     or exists(select from public.miauboxd_social_reviews where kind=4)
     or exists(select from public.miauboxd_community_posts where kind=4)
     or exists(select from public.miauboxd_social_activity where work_key=k)
     or exists(select from public.miauboxd_social_feed_v2(true) f where f.work->>'kind'='4') then
    raise exception 'Legacy client received a book';
  end if;
  ok:=public.miauboxd_social_sync_v5(r2,r3,now()-interval '1 second',
    jsonb_build_array(film||'{"title":"Film edited from old app"}',book||'{"kind":1,"title":"Stale kind"}'),'[]','[]');
  if (ok->>'applied')::boolean is distinct from true then raise exception 'Legacy sync failed'; end if;
  if not exists(select from public.miauboxd_social_works where title='Film edited from old app') then
    raise exception 'Legacy film edit was not applied';
  end if;
  if public.miauboxd_social_withdraw_reviews('[{"kind":4,"catalog_id":"isbn:9780140449136","episode":0}]',now()) is distinct from true then
    raise exception 'Legacy withdrawal interfered with unrelated revision';
  end if;
  perform set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
  if not exists(select from public.miauboxd_social_works where kind=4 and status=2)
     or not exists(select from public.miauboxd_social_reviews where kind=4 and rating=9)
     or not exists(select from public.miauboxd_social_activity where work_key=k)
     or not exists(select from public.miauboxd_community_posts where kind=4) then
    raise exception 'Legacy sync destroyed newer book records';
  end if;
  perform set_config('request.jwt.claim.sub',stranger::text,true);
  insert into public.miauboxd_social_profiles(username,display_name) values('compat_beta','Compatible viewer');
  if not exists(select from public.miauboxd_social_works where user_id=owner_id and kind=4) then
    raise exception 'Eligible current viewer cannot see a public book';
  end if;
  perform set_config('request.headers','{}',true);
  if exists(select from public.miauboxd_social_works where user_id=owner_id and kind=4)
     or not exists(select from public.miauboxd_social_works where user_id=owner_id and kind=1) then
    raise exception 'Legacy viewer was exposed to books or lost the film';
  end if;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  update public.miauboxd_social_profiles set is_private=true where user_id=owner_id;
  perform set_config('request.jwt.claim.sub',stranger::text,true);
  perform set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
  if exists(select from public.miauboxd_social_works where user_id=owner_id)
     or exists(select from public.miauboxd_social_reviews where user_id=owner_id)
     or exists(select from public.miauboxd_community_posts where author_id=owner_id) then
    raise exception 'Capability exposed work from a private profile';
  end if;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  ok:=public.miauboxd_social_sync_v5(r3,r4,now(),jsonb_build_array(film),'[]','[]');
  if (ok->>'applied')::boolean is distinct from true
     or exists(select from public.miauboxd_social_works where kind=4) then
    raise exception 'Current client cannot remove its book from projection';
  end if;
end;
$test$;
rollback;
