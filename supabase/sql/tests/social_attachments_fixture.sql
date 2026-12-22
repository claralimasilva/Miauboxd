-- Run with psql -X -v ON_ERROR_STOP=1 on a blank disposable database.
create role authenticated;
create role anon;
create role service_role bypassrls;
create schema auth;
create schema miauboxd_private;
create function auth.uid() returns uuid language sql stable as
 $$select nullif(current_setting('test.actor',true),'')::uuid$$;
grant usage on schema auth to authenticated;
create table public.miauboxd_community_posts(id uuid primary key, author_id uuid, moderated boolean, is_private boolean);
create table public.miauboxd_social_reviews(user_id uuid, kind smallint, catalog_id text, episode integer, is_private boolean,
 primary key(user_id,kind,catalog_id,episode));
alter table public.miauboxd_community_posts enable row level security;
alter table public.miauboxd_social_reviews enable row level security;
grant select on public.miauboxd_community_posts,public.miauboxd_social_reviews to authenticated;
create policy post_fixture on public.miauboxd_community_posts for select to authenticated
 using (not is_private or author_id=auth.uid());
create policy review_fixture on public.miauboxd_social_reviews for select to authenticated
 using (not is_private or user_id=auth.uid());
\ir ../batch_64_social_attachments.sql
insert into public.miauboxd_community_posts values
 ('20000000-0000-4000-a000-000000000001','10000000-0000-4000-a000-000000000001',false,false);
insert into public.miauboxd_social_reviews values
 ('10000000-0000-4000-a000-000000000001',4,'fixture',0,true);

set role service_role;
do $$
declare owner_id constant uuid:='10000000-0000-4000-a000-000000000001';
  other_id constant uuid:='10000000-0000-4000-a000-000000000002';
  post_id constant uuid:='20000000-0000-4000-a000-000000000001';
  p uuid; r uuid;
begin
 if public.miauboxd_social_attachment_reserve(other_id,post_id,null,null,null,'image/gif') is not null then
  raise exception 'other account reserved attachment';
 end if;
 p:=public.miauboxd_social_attachment_reserve(owner_id,post_id,null,null,null,'image/gif');
 if p is null or not public.miauboxd_social_attachment_finish(owner_id,p,'post-v1') then
  raise exception 'post attach failed';
 end if;
 if public.miauboxd_social_attachment_reserve(owner_id,post_id,null,null,null,'image/gif') is not null then
  raise exception 'duplicate attachment';
 end if;
 r:=public.miauboxd_social_attachment_reserve(owner_id,null,4::smallint,'fixture',0,'image/png');
 if r is null or not public.miauboxd_social_attachment_finish(owner_id,r,'review-v1') then
  raise exception 'review attach failed';
 end if;
end $$;
reset role;
set role authenticated;
set test.actor='10000000-0000-4000-a000-000000000002';
do $$begin
 if (select count(id) from public.miauboxd_social_attachments)<>1 then raise exception 'hidden review leaked or allowed post missing'; end if;
 if has_column_privilege(current_user,'public.miauboxd_social_attachments','version','SELECT') then raise exception 'version leaked'; end if;
 if has_function_privilege(current_user,'public.miauboxd_social_attachment_reserve(uuid,uuid,smallint,text,integer,text)','EXECUTE') then raise exception 'can call trusted reserve'; end if;
end$$;
reset role;
update public.miauboxd_community_posts set is_private=true;
set role authenticated;
do $$begin
 if (select count(id) from public.miauboxd_social_attachments)<>0 then raise exception 'visibility change not honored'; end if;
end$$;
set test.actor='10000000-0000-4000-a000-000000000001';
do $$begin
 if (select count(id) from public.miauboxd_social_attachments)<>2 then raise exception 'owner cannot see own private attachments'; end if;
end$$;
reset role;
delete from public.miauboxd_community_posts;
delete from public.miauboxd_social_reviews;
do $$begin
 if (select count(*) from public.miauboxd_social_attachments where state='cleanup' and version in ('post-v1','review-v1'))<>2
 then raise exception 'did not retain exact cleanup versions'; end if;
end$$;
insert into public.miauboxd_community_posts values
 ('20000000-0000-4000-a000-000000000002','10000000-0000-4000-a000-000000000001',false,true);
set role service_role;
do $$
declare r uuid;
begin
 if public.miauboxd_social_attachment_link_giphy(
  '10000000-0000-4000-a000-000000000002','20000000-0000-4000-a000-000000000002',null,null,null,'ValidGif') is not null
 then raise exception 'non-owner can attach GIF'; end if;
 r:=public.miauboxd_social_attachment_link_giphy(
  '10000000-0000-4000-a000-000000000001','20000000-0000-4000-a000-000000000002',null,null,null,'ValidGif');
 if r is null or not exists(select 1 from public.miauboxd_social_attachments
  where id=r and state='ready' and version is null and giphy_id='ValidGif')
 then raise exception 'GIPHY reference must not occupy S3'; end if;
end$$;
reset role;
set role authenticated;
set test.actor='10000000-0000-4000-a000-000000000002';
do $$begin
 if exists(select giphy_id from public.miauboxd_social_attachments where giphy_id='ValidGif')
 then raise exception 'GIPHY ID leaked from private parent'; end if;
end$$;
reset role;
