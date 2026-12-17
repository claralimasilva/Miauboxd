-- New version leaves installed clients' summary function unchanged.
begin;
create index if not exists miauboxd_replies_latest
  on public.miauboxd_social_replies(review_id,created_at desc,id desc);
create or replace function public.miauboxd_social_review_interaction_summary_v2(targets uuid[])
returns table(review_id uuid,likes bigint,liked boolean,replies bigint,preview jsonb)
language sql stable security invoker set search_path=''
as $fn$
 select s.review_id,s.likes,s.liked,s.replies,p.value
 from public.miauboxd_social_review_interaction_summary(targets) s
 left join lateral (
   select jsonb_build_object(
      'id',x.id,'author_id',x.author_id,'body',x.body,'reply_to',x.reply_to,
      'author',jsonb_build_object('username',a.username,'display_name',a.display_name,'avatar',a.avatar),
      'recipient',case when b.user_id is not null then jsonb_build_object('username',b.username) end
   ) as value
   from public.miauboxd_social_replies x
   join public.miauboxd_social_profiles a on a.user_id=x.author_id
   left join public.miauboxd_social_profiles b on b.user_id=x.reply_to
   where x.review_id=s.review_id
   order by x.created_at desc,x.id desc limit 1
 ) p on true
 where auth.uid() is not null and cardinality(targets)<=21;
$fn$;
revoke all on function public.miauboxd_social_review_interaction_summary_v2(uuid[]) from public,anon,authenticated;
grant execute on function public.miauboxd_social_review_interaction_summary_v2(uuid[]) to authenticated;
commit;
