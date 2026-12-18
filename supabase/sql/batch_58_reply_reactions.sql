-- Keep existing review RPC signatures; add per-reply reactions in community.
begin;
create or replace function public.miauboxd_social_review_interaction_summary_v2(targets uuid[])
returns table(review_id uuid,likes bigint,liked boolean,replies bigint,preview jsonb)
language sql stable security invoker set search_path=''
as $fn$
 select s.review_id,s.likes,s.liked,s.replies,p.value
 from public.miauboxd_social_review_interaction_summary(targets) s
 left join lateral (
   select jsonb_build_object(
      'id',x.id,'author_id',x.author_id,'body',x.body,'reply_to',x.reply_to,
      'author',jsonb_build_object('username',a.username,'display_name',a.display_name,'avatar',a.avatar,'photo_png',a.photo_png),
      'recipient',case when b.user_id is not null then jsonb_build_object('username',b.username) end,
      'likes',(select count(*) from public.miauboxd_social_review_likes l where l.review_id=x.review_id and l.reply_id=x.id),
      'liked',exists(select 1 from public.miauboxd_social_review_likes l where l.review_id=x.review_id and l.reply_id=x.id and l.actor_id=auth.uid())
   ) as value
   from public.miauboxd_social_replies x
   join public.miauboxd_social_profiles a on a.user_id=x.author_id
   left join public.miauboxd_social_profiles b on b.user_id=x.reply_to
   where x.review_id=s.review_id
   order by x.created_at desc,x.id desc limit 1
 ) p on true
 where auth.uid() is not null and cardinality(targets)<=21;
$fn$;
-- Extend the currently installed feed definition without replacing its privacy or event rules.
do $feed$
declare
 body text;
 old_author constant text := 'jsonb_build_object(''username'',p.username,''avatar'',p.avatar)';
 new_author constant text := 'jsonb_build_object(''username'',p.username,''avatar'',p.avatar,''photo_png'',p.photo_png)';
begin
 -- The weekly digest wraps the feed and moves the original SQL to _rows.
 if to_regprocedure('public.miauboxd_social_feed_v2_rows(boolean,integer,integer,uuid,text)') is not null then
  select pg_get_functiondef('public.miauboxd_social_feed_v2_rows(boolean,integer,integer,uuid,text)'::regprocedure) into body;
 else
  select pg_get_functiondef('public.miauboxd_social_feed_v2(boolean,integer,integer,uuid,text)'::regprocedure) into body;
 end if;
 if position(new_author in body)>0 then return; end if;
 if position(old_author in body)=0 then raise exception 'Unexpected feed definition; review manually'; end if;
 execute replace(body,old_author,new_author);
end $feed$;
create table if not exists public.miauboxd_community_reply_likes (
 actor_id uuid not null default auth.uid() references public.miauboxd_social_profiles(user_id) on delete cascade,
 reply_id uuid not null references public.miauboxd_community_replies(id) on delete cascade,
 primary key(actor_id,reply_id)
);
create index if not exists community_reply_likes_target on public.miauboxd_community_reply_likes(reply_id);
alter table public.miauboxd_community_reply_likes enable row level security;
revoke all on public.miauboxd_community_reply_likes from public,anon,authenticated;
grant select,delete on public.miauboxd_community_reply_likes to authenticated;
grant insert(reply_id) on public.miauboxd_community_reply_likes to authenticated;
create policy community_reply_likes_read on public.miauboxd_community_reply_likes for select to authenticated
using(exists(select 1 from public.miauboxd_community_replies r where r.id=reply_id)
 and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=actor_id and not p.moderated));
create policy community_reply_likes_insert on public.miauboxd_community_reply_likes for insert to authenticated
with check(actor_id=(select auth.uid())
 and exists(select 1 from public.miauboxd_community_replies r where r.id=reply_id)
 and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=actor_id and not p.moderated));
create policy community_reply_likes_delete on public.miauboxd_community_reply_likes for delete to authenticated
using(actor_id=(select auth.uid()));
create function public.miauboxd_community_reply_reactions(root uuid,targets uuid[])
returns table(target_id uuid,total bigint,liked boolean)
language sql stable security invoker set search_path='' as $fn$
 select r.id,count(l.reply_id),coalesce(bool_or(l.actor_id=auth.uid()),false)
 from public.miauboxd_community_replies r
 left join public.miauboxd_community_reply_likes l on l.reply_id=r.id
 where r.post_id=root and r.id=any(targets) and cardinality(targets)<=20 and auth.uid() is not null
 group by r.id;
$fn$;
create function public.miauboxd_community_set_reply_like(root uuid,target uuid,wanted boolean)
returns table(target_id uuid,total bigint,liked boolean)
language plpgsql security invoker set search_path='' as $fn$
begin
 if auth.uid() is null or wanted is null or not exists(
  select 1 from public.miauboxd_community_replies r where r.id=target and r.post_id=root
 ) then raise exception 'Reply unavailable' using errcode='42501'; end if;
 if wanted then
  insert into public.miauboxd_community_reply_likes(reply_id) values(target)
  on conflict(actor_id,reply_id) do nothing;
 else
  delete from public.miauboxd_community_reply_likes where actor_id=auth.uid() and reply_id=target;
 end if;
 return query select * from public.miauboxd_community_reply_reactions(root,array[target]);
end;
$fn$;
revoke all on function public.miauboxd_community_reply_reactions(uuid,uuid[]) from public,anon,authenticated;
revoke all on function public.miauboxd_community_set_reply_like(uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.miauboxd_community_reply_reactions(uuid,uuid[]) to authenticated;
grant execute on function public.miauboxd_community_set_reply_like(uuid,uuid,boolean) to authenticated;
-- The production shared OAuth installation has an additional app-specific guard.
-- Disposable CI has no OAuth hook. Do not weaken the hook or add broad prefixes.
do $guard$
declare body text; anchor constant text := '''/rpc/miauboxd_community_interaction_summary''';
begin
 if to_regprocedure('miau_oauth_private.pre_request()') is not null then
  select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) into body;
  if position(anchor in body)=0 or position('miau_oauth_private.app_allowed(''miauboxd'')' in body)=0
  then raise exception 'Unexpected OAuth guard'; end if;
  execute replace(body,anchor,anchor||', ''/rpc/miauboxd_community_reply_reactions'', ''/rpc/miauboxd_community_set_reply_like''');
  execute 'create policy miau_oauth_pilot_guard on public.miauboxd_community_reply_likes as restrictive for all to authenticated using ((select miau_oauth_private.app_allowed(''miauboxd''))) with check ((select miau_oauth_private.app_allowed(''miauboxd'')))';
 end if;
end $guard$;
notify pgrst,'reload schema';
commit;
