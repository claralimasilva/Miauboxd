-- Bounded summary for one page of traditional reviews. Existing RLS applies.
begin;
create or replace function public.miauboxd_social_review_interaction_summary(targets uuid[])
returns table(review_id uuid,likes bigint,liked boolean,replies bigint)
language sql stable security invoker set search_path=''
as $fn$
 select r.id,
   (select count(*) from public.miauboxd_social_review_likes l
     where l.review_id=r.id and l.target_id=r.id),
   exists(select 1 from public.miauboxd_social_review_likes l
     where l.review_id=r.id and l.target_id=r.id and l.actor_id=auth.uid()),
   (select count(*) from public.miauboxd_social_replies x where x.review_id=r.id)
 from public.miauboxd_social_reviews r
 where auth.uid() is not null and cardinality(targets)<=21 and r.id=any(targets);
$fn$;
revoke all on function public.miauboxd_social_review_interaction_summary(uuid[]) from public,anon,authenticated;
grant execute on function public.miauboxd_social_review_interaction_summary(uuid[]) to authenticated;
commit;
