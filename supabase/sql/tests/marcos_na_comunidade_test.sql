-- Run after batch_70 and batch_72_marcos_na_comunidade.sql.
begin;
-- Earlier tests may leave accounts behind; this transaction is rolled back.
delete from public.miauboxd_social_profiles;
create function pg_temp.act(n integer) returns void language sql as $$
  select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-00000000000'||n,true);
$$;
create temp table lib(k text primary key,kind smallint,status smallint) on commit drop;
create temp table clock(t timestamptz,rev uuid) on commit drop;
insert into clock values(now()-interval '1 hour','00000000-0000-0000-0000-000000000000');
grant all on lib,clock to authenticated;
-- One upload of the whole library, as the app does. Settings made by one
-- request never reach the next, so they are cleared as a new transaction would.
create function pg_temp.sync() returns void language plpgsql as $$
declare next uuid:=gen_random_uuid(); result jsonb;
begin
  perform set_config('miauboxd.works_removed','',true);
  perform pg_temp.act(1);
  update clock set t=t+interval '1 minute';
  result:=public.miauboxd_social_sync_v5((select rev from clock),next,(select t from clock),
    (select coalesce(jsonb_agg(jsonb_build_object('work_key',repeat(k,64),'kind',kind,'status',status,
      'favorite',false,'title','Work '||k,'catalog_id','tmdb:movie:'||ascii(k),'platform',0)),'[]') from lib),
    '[]','[]');
  if (result->>'applied')::boolean is distinct from true then raise exception 'Upload refused %',result; end if;
  update clock set rev=next;
end $$;
create function pg_temp.put(p_k text,p_kind integer,p_status integer) returns void language plpgsql as $$
begin
  insert into lib values(p_k,p_kind,p_status) on conflict(k) do update set status=excluded.status;
  perform pg_temp.sync();
end $$;
-- What another account sees, oldest first, as "work:event".
create function pg_temp.seen(p_kind smallint default null) returns text language plpgsql as $$
declare r text;
begin
  perform pg_temp.act(2);
  select coalesce(string_agg(right(work->>'title',1)||':'||event_type,' '
    order by right(work->>'title',1),event_type desc),'') into r
    from public.miauboxd_public_feed_v1(p_kind,include_milestones=>true);
  perform pg_temp.act(1);
  return r;
end $$;
create function pg_temp.expect(what text,wanted text) returns void language plpgsql as $$
begin
  if pg_temp.seen()<>wanted then raise exception '% -> expected [%], got [%]',what,wanted,pg_temp.seen(); end if;
end $$;

set local role authenticated;
select set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
select pg_temp.act(2);
insert into public.miauboxd_social_profiles(username,display_name) values('mark_reader','Reader');
select pg_temp.act(1);
insert into public.miauboxd_social_profiles(username,display_name) values('mark_author','Author');
update public.miauboxd_social_profiles
  set is_private=false,share_library=true,share_activity=true,share_progress=true,share_reviews=true;

do $t$
begin
  if (select share_milestones from public.miauboxd_social_profiles where username='mark_author') then
    raise exception 'On by default'; end if;
  insert into lib values('a',0,0),('b',1,0),('c',4,0),('d',3,0),('e',2,1);
  perform pg_temp.sync();
  perform pg_temp.put('a',0,1);
  perform pg_temp.expect('Off by default','');

  update public.miauboxd_social_profiles set share_milestones=true where user_id=auth.uid();
  perform pg_temp.sync();
  perform pg_temp.expect('Turning on replays nothing','');

  -- 0 series, 1 film, 2 anime, 3 game, 4 book.
  perform pg_temp.put('a',0,0); perform pg_temp.put('a',0,1);
  perform pg_temp.put('b',1,1); perform pg_temp.put('c',4,1);
  perform pg_temp.put('d',3,1);
  perform pg_temp.expect('Only series, anime and games start','a:started d:started');
  perform pg_temp.put('b',1,2); perform pg_temp.put('c',4,2); perform pg_temp.put('e',2,2);
  perform pg_temp.expect('Finished','a:started b:completed c:completed d:started e:completed');
  perform pg_temp.put('a',0,3); perform pg_temp.put('a',0,1);
  perform pg_temp.put('a',0,2);
  perform pg_temp.expect('Start survives a pause and the end','a:started a:completed b:completed c:completed d:started e:completed');
  if pg_temp.seen(1::smallint)<>'b:completed' then raise exception 'Kind filter'; end if;

  -- Undo withdraws.
  perform pg_temp.put('a',0,1);
  perform pg_temp.expect('Back from finished','a:started b:completed c:completed d:started e:completed');
  perform pg_temp.put('a',0,0); perform pg_temp.put('d',3,4); perform pg_temp.put('b',1,0);
  perform pg_temp.expect('Back to the list','c:completed d:started e:completed');

  -- Added already watched counts; an import and a relinked work do not.
  perform pg_temp.put('f',1,2);
  perform pg_temp.expect('Added as watched','c:completed d:started e:completed f:completed');
  delete from lib where k='f'; perform pg_temp.put('0',1,2);
  perform pg_temp.expect('Relinked','c:completed d:started e:completed');
  insert into lib select n::text,1,2 from generate_series(1,6) n; perform pg_temp.sync();
  perform pg_temp.expect('Import','c:completed d:started e:completed');

  -- Hiding removes it; showing it again must not announce it.
  insert into public.miauboxd_social_hidden_works(work_key) values(repeat('e',64));
  perform pg_temp.sync();
  perform pg_temp.expect('Hidden','c:completed d:started');
  delete from public.miauboxd_social_hidden_works;
  perform pg_temp.sync();
  perform pg_temp.expect('Shown again','c:completed d:started');
  perform pg_temp.put('b',1,2);
  perform pg_temp.expect('Normal again afterwards','b:completed c:completed d:started');
end $t$;

-- Older apps keep what they had, and never receive books.
do $t$ declare n integer; at timestamptz; last uuid; r record; begin
  perform pg_temp.act(2);
  if exists(select 1 from public.miauboxd_public_feed_v1()) then raise exception 'Unknown events sent to an old app'; end if;
  for i in 1..4 loop
    select * into r from public.miauboxd_public_feed_v1(null,at,last,1,include_milestones=>true);
    exit when not found;
    n:=i; at:=r.happened_at; last:=r.id;
    if r.episode is not null or r.body is not null then raise exception 'Unexpected detail'; end if;
  end loop;
  if n<>3 then raise exception 'Pages lost rows: %',n; end if;
  perform set_config('request.headers','{}',true);
  if pg_temp.seen()<>'b:completed d:started' then raise exception 'Book sent to an old client'; end if;
  perform set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
end $t$;

-- Privacy: each choice hides at once, and what was erased does not return.
create function pg_temp.after(change text,restore text) returns void language plpgsql as $$
begin
  begin
    execute change;
    if pg_temp.seen()<>'' then raise exception '% still shows [%]',change,pg_temp.seen(); end if;
    if restore<>'' then
      execute restore; perform pg_temp.sync();
      if pg_temp.seen()<>'' then raise exception '% brought back [%]',restore,pg_temp.seen(); end if;
    end if;
    raise exception using errcode='ZZ001';
  exception when sqlstate 'ZZ001' then null; end;
end $$;
select pg_temp.act(1);
select pg_temp.after('update public.miauboxd_social_profiles set '||c||'='||off||' where user_id=auth.uid()',
                     'update public.miauboxd_social_profiles set '||c||'='||back||' where user_id=auth.uid()')
 from (values('share_milestones','false','true'),('share_activity','false','true'),
   ('is_private','true','false'),('share_library','false','true')) x(c,off,back);
select pg_temp.after($$insert into public.miauboxd_social_blocks(blocked_id)
 values('00000000-0000-0000-0000-000000000002')$$,'');
reset role;
set local session_replication_role=replica;
select pg_temp.after('update public.miauboxd_social_profiles set moderated=true where username=''mark_author''','');
set local session_replication_role=origin;
-- An accepted follower of a private profile does not see it here either.
do $t$ declare p regprocedure:='public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text,boolean)'; begin
  if has_function_privilege('anon',p,'execute') or (select prosecdef from pg_proc where oid=p)
    or has_table_privilege('anon','public.miauboxd_social_milestones','select')
    or has_table_privilege('authenticated','public.miauboxd_social_milestones','insert')
    or has_table_privilege('authenticated','public.miauboxd_social_milestones','update')
    or has_function_privilege('authenticated','miauboxd_private.add_milestone(uuid,text,smallint)','execute') then
    raise exception 'Milestones exposed'; end if;
end $t$;
set local role authenticated;
select set_config('request.jwt.claim.sub','',true);
do $t$ begin
  if exists(select 1 from public.miauboxd_public_feed_v1(include_milestones=>true))
    or exists(select 1 from public.miauboxd_social_milestones) then raise exception 'Read without an account'; end if;
end $t$;
rollback;
