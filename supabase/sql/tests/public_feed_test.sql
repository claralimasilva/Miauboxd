-- Run after the social chain, friendships and batch_70_public_feed.sql.
begin;
-- Earlier tests may leave accounts behind; this transaction is rolled back.
delete from public.miauboxd_social_profiles;
create function pg_temp.act(n integer) returns void language sql as $$
  select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-00000000000'||n,true);
$$;
create function pg_temp.feed() returns bigint language sql as $$
  select count(*) from public.miauboxd_public_feed_v1();
$$;
set local role authenticated;
select set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);

-- 1 publishes, 2 reads without following, 3 is private and accepted 2.
select pg_temp.act(1);
insert into public.miauboxd_social_profiles(username,display_name) values('feed_author','Author');
update public.miauboxd_social_profiles
  set is_private=false,share_library=true,share_activity=true,share_progress=true,share_reviews=true;
select public.miauboxd_social_sync_v5(
 '00000000-0000-0000-0000-000000000000','71000000-0000-0000-0000-000000000001',now(),
 jsonb_build_array(
  jsonb_build_object('work_key',repeat('a',64),'kind',1,'status',2,'favorite',false,'title','Film','catalog_id','tmdb:movie:1','platform',0),
  jsonb_build_object('work_key',repeat('b',64),'kind',4,'status',2,'favorite',false,'title','Book','catalog_id','isbn:9780140449136','platform',0),
  jsonb_build_object('work_key',repeat('c',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 '[]',jsonb_build_array(
  jsonb_build_object('work_key',repeat('a',64),'kind',1,'catalog_id','tmdb:movie:1','episode',0,'rating',8,'review','Review body'),
  jsonb_build_object('work_key',repeat('b',64),'kind',4,'catalog_id','isbn:9780140449136','episode',0,'rating',9,'review','')));
insert into public.miauboxd_community_posts(id,work_key,kind,catalog_id,body)
 values('72000000-0000-0000-0000-000000000001',repeat('a',64),1,'tmdb:movie:1','Public post');
insert into public.miauboxd_community_posts(id,work_key,kind,catalog_id,body,is_private)
 values('72000000-0000-0000-0000-000000000002',repeat('a',64),1,'tmdb:movie:1','Private post',true);
-- Status activity is follower-only and must never be listed.
reset role;
insert into public.miauboxd_social_activity(user_id,work_key)
 values('00000000-0000-0000-0000-000000000001',repeat('c',64));
set local role authenticated;
do $t$ begin
  if not exists(select 1 from public.miauboxd_social_activity) then raise exception 'Fixture without activity'; end if;
  if pg_temp.feed()<>0 then raise exception 'Own rows in the community feed'; end if;
end $t$;

select pg_temp.act(3);
insert into public.miauboxd_social_profiles(username,display_name) values('feed_private','Private');
update public.miauboxd_social_profiles
  set is_private=true,discoverable=true,share_library=true,share_reviews=true;
select public.miauboxd_social_sync_v5(
 '00000000-0000-0000-0000-000000000000','71000000-0000-0000-0000-000000000003',now(),
 jsonb_build_array(jsonb_build_object('work_key',repeat('d',64),'kind',1,'status',2,'favorite',false,'title','Hidden','catalog_id','tmdb:movie:2','platform',0)),
 '[]',jsonb_build_array(jsonb_build_object('work_key',repeat('d',64),'kind',1,'catalog_id','tmdb:movie:2','episode',0,'rating',8,'review','Followers only')));

select pg_temp.act(2);
insert into public.miauboxd_social_profiles(username,display_name) values('feed_reader','Reader');
reset role;
-- Distinct dates make the order and the cursor observable. One tie on purpose.
update public.miauboxd_social_reviews set published_at='2026-01-01 10:00:00.123456+00' where kind=1;
update public.miauboxd_social_reviews set published_at='2026-01-01 10:00:00.123457+00' where kind=4;
update public.miauboxd_community_posts set created_at='2026-01-01 10:00:00.123456+00';
set local session_replication_role=replica;
insert into public.miauboxd_social_follows(follower_id,followed_id,accepted)
 values('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000003',true);
set local session_replication_role=origin;
set local role authenticated;
select pg_temp.act(2);
do $t$
declare r record; seen text[]:='{}'; at timestamptz; last uuid; review_id uuid;
begin
  if not exists(select 1 from public.miauboxd_social_reviews where review='Followers only') then
    raise exception 'Fixture: accepted follower should read the private review'; end if;
  if pg_temp.feed()<>3 then raise exception 'Expected review, rating and post, got %',pg_temp.feed(); end if;
  if exists(select 1 from public.miauboxd_public_feed_v1() where user_id<>'00000000-0000-0000-0000-000000000001') then
    raise exception 'Private profile listed'; end if;
  if exists(select 1 from public.miauboxd_public_feed_v1() where event_type='activity' or work->>'title'='Series') then
    raise exception 'Follower-only activity listed'; end if;
  if exists(select 1 from public.miauboxd_public_feed_v1() where body is not null) then
    raise exception 'List leaked a body'; end if;
  if exists(select 1 from public.miauboxd_public_feed_v1(null,null,null,20,'72000000-0000-0000-0000-000000000002','post')) then
    raise exception 'Private post opened'; end if;
  if (select body from public.miauboxd_public_feed_v1(null,null,null,1,'72000000-0000-0000-0000-000000000001','post')) is distinct from 'Public post' then
    raise exception 'Post not opened'; end if;
  select id into review_id from public.miauboxd_public_feed_v1() where event_type='review';
  if (select body from public.miauboxd_public_feed_v1(null,null,null,1,review_id,'review')) is distinct from 'Review body'
    or exists(select 1 from public.miauboxd_public_feed_v1(null,null,null,1,review_id,'post')) then
    raise exception 'Review target wrong'; end if;
  if (select count(*) from public.miauboxd_public_feed_v1(1::smallint))<>2
    or (select event_type from public.miauboxd_public_feed_v1(4::smallint)) is distinct from 'rating'
    or (select count(*) from public.miauboxd_public_feed_v1(3::smallint))<>0 then
    raise exception 'Kind filter wrong'; end if;
  -- One row at a time: nothing skipped or repeated, even with equal dates.
  loop
    select * into r from public.miauboxd_public_feed_v1(null,at,last,1);
    exit when not found;
    if r.id::text=any(seen) then raise exception 'Repeated row'; end if;
    if cardinality(seen)=0 and r.event_type<>'rating' then raise exception 'Newest first'; end if;
    seen:=seen||r.id::text; at:=r.happened_at; last:=r.id;
    if cardinality(seen)>3 then raise exception 'Endless pages'; end if;
  end loop;
  if cardinality(seen)<>3 then raise exception 'Pagination lost rows: %',cardinality(seen); end if;
  if (select count(*) from public.miauboxd_public_feed_v1(null,null,null,0))<>1 then raise exception 'Page size'; end if;
end $t$;
-- Old clients never receive books.
select set_config('request.headers','{}',true);
do $t$ begin
  if exists(select 1 from public.miauboxd_public_feed_v1() where (work->>'kind')::int=4) then
    raise exception 'Book sent to an old client'; end if;
end $t$;
select set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);

-- Each withdrawal takes effect at once. Every block restores the fixture.
create function pg_temp.expect_after(change text, expected bigint) returns void language plpgsql as $$
declare n bigint;
begin
  begin
    execute change;
    set local role authenticated;
    perform pg_temp.act(2);
    n:=pg_temp.feed();
    raise exception using errcode='ZZ001';
  exception when sqlstate 'ZZ001' then null;
  end;
  if n is distinct from expected then raise exception '% -> expected %, got %',change,expected,n; end if;
end $$;
reset role;
set local session_replication_role=replica;
select pg_temp.expect_after('update public.miauboxd_social_profiles set display_name=display_name',3);
select pg_temp.expect_after('update public.miauboxd_social_profiles set is_private=true',0);
select pg_temp.expect_after('update public.miauboxd_social_profiles set moderated=true',0);
select pg_temp.expect_after('update public.miauboxd_social_profiles set share_reviews=false',0);
select pg_temp.expect_after('update public.miauboxd_social_profiles set share_library=false',0);
select pg_temp.expect_after('update public.miauboxd_social_reviews set moderated=true',1);
select pg_temp.expect_after('update public.miauboxd_community_posts set moderated=true',2);
select pg_temp.expect_after('update public.miauboxd_community_posts set is_private=true',2);
select pg_temp.expect_after('update public.miauboxd_social_reviews set published_at=null',1);
select pg_temp.expect_after($$insert into public.miauboxd_social_hidden_works(user_id,work_key)
 values('00000000-0000-0000-0000-000000000001',repeat('a',64))$$,1);
select pg_temp.expect_after($$insert into public.miauboxd_social_blocks(blocker_id,blocked_id)
 values('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002')$$,0);
select pg_temp.expect_after($$insert into public.miauboxd_social_blocks(blocker_id,blocked_id)
 values('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001')$$,0);
set local session_replication_role=origin;

do $t$ declare p regprocedure:='public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text)'; begin
  if has_function_privilege('anon',p,'execute') then raise exception 'Anonymous feed allowed'; end if;
  if (select prosecdef from pg_proc where oid=p) then raise exception 'Feed bypasses RLS'; end if;
end $t$;
set local role authenticated;
select set_config('request.jwt.claim.sub','',true);
do $t$ begin
  if pg_temp.feed()<>0 then raise exception 'Feed without an account'; end if;
end $t$;
rollback;
