-- Run after the standard local auth fixtures and all social schema scripts.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,discoverable=true,share_library=true,share_reviews=true;

do $t$
declare
  k text := repeat('a',64);
  cid text := 'openlibrary:OL123W';
  r1 uuid := '10000000-0000-0000-0000-000000000001';
  r2 uuid := '10000000-0000-0000-0000-000000000002';
  book jsonb := jsonb_build_object('work_key',k,'kind',4,'status',1,'favorite',false,'title','Synthetic book','catalog_id',cid,'platform',0);
  review_payload jsonb := jsonb_build_object('work_key',k,'kind',4,'catalog_id',cid,'episode',0,'rating',9,'review','First review');
  works jsonb;
begin
  select jsonb_agg(jsonb_build_object(
    'work_key',repeat((x+1)::text,64),'kind',x,'status',1,'favorite',false,
    'title','Existing media ' || x,'catalog_id','test:existing:' || x,'platform',0))
  into works from generate_series(0,3) x;
  works := works || jsonb_build_array(book);
  perform public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000',r1,now()-interval '1 second',works,'[]',jsonb_build_array(review_payload));
  if (select count(*) from public.miauboxd_social_works)<>5 then raise exception 'Five media kinds not stored'; end if;
  if (select average_rating from public.miauboxd_social_review_summary(4::smallint,cid,0)) is distinct from 4.5 then
    raise exception 'Book review or aggregate missing';
  end if;
  perform public.miauboxd_social_sync_v5(r1,r2,now(),works,'[]',jsonb_build_array(review_payload || '{"review":"Edited review"}'));
  if not exists(select from public.miauboxd_social_reviews r where r.kind=4 and r.review='Edited review') then raise exception 'Owner edit missing'; end if;
  insert into public.miauboxd_community_posts(work_key,kind,catalog_id,body) values(k,4,cid,'Book post');
  begin
    insert into public.miauboxd_community_posts(work_key,kind,catalog_id,episode,body) values(k,4,cid,1,'Episode is unsupported');
    raise exception 'Book episode accepted';
  exception when check_violation then null;
  end;
end $t$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
do $t$ begin
  if (select count(*) from public.miauboxd_social_reviews where kind=4)<>1 then raise exception 'Opt-in book review hidden'; end if;
  update public.miauboxd_community_posts set body='Unauthorized' where kind=4;
  if found then raise exception 'Foreign book post editable'; end if;
  delete from public.miauboxd_community_posts where kind=4;
  if found then raise exception 'Foreign book post deletable'; end if;
end $t$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set share_reviews=false;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
  if exists(select from public.miauboxd_social_reviews where kind=4)
     or exists(select from public.miauboxd_community_posts where kind=4)
  then raise exception 'Withdrawn book data visible'; end if;
end $t$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
delete from public.miauboxd_community_posts where kind=4;
do $t$ begin
  if exists(select from public.miauboxd_community_posts where kind=4) then raise exception 'Owner could not delete book post'; end if;
  if has_table_privilege('anon','public.miauboxd_social_reviews','SELECT')
     or has_table_privilege('anon','public.miauboxd_community_posts','SELECT')
  then raise exception 'Anonymous book data grant'; end if;
end $t$;
rollback;
