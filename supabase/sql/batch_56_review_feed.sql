-- Batch 56: one chronological feed, preserving all existing RLS policies.
-- Legacy review rows have no publication date: do not invent one.
begin;
alter table public.miauboxd_social_reviews add column if not exists published_at timestamptz;
create or replace function miauboxd_private.stamp_review_publication()
returns trigger language plpgsql security invoker set search_path=''
as $fn$
begin
  if btrim(new.review)='' and new.rating is null and new.emotion is null then
    new.published_at:=null;
  elsif tg_op='INSERT' then
    new.published_at:=clock_timestamp();
  elsif (new.review,new.rating,new.emotion) is distinct from (old.review,old.rating,old.emotion) then
    new.published_at:=coalesce(old.published_at,clock_timestamp());
  end if;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.stamp_review_publication() from public,anon,authenticated;
create trigger stamp_review_publication before insert or update of review,rating,emotion
on public.miauboxd_social_reviews for each row execute function miauboxd_private.stamp_review_publication();

create or replace function public.miauboxd_social_feed_v2(
  own boolean default false, page_offset integer default 0,
  page_limit integer default 20, target_id uuid default null, target_type text default null
)
returns table(id uuid,user_id uuid,happened_at timestamptz,episode integer,
  event_type text,work jsonb,author jsonb,body text,spoiler_reported boolean)
language sql stable security invoker set search_path=''
as $fn$
  with actors as (
    select auth.uid() as actor where own and auth.uid() is not null
    union
    select f.followed_id from public.miauboxd_social_follows f
      where not own and f.follower_id=auth.uid() and f.accepted
  ), events as (
    select a.id,a.user_id,a.work_key,a.happened_at,a.episode,
      'activity'::text as event_type,null::text as body,false as spoiler_reported,
      null::smallint as rating,null::smallint as emotion
    from public.miauboxd_social_activity a join actors x on x.actor=a.user_id
    where not a.moderated
    union all
    select p.id,p.author_id,p.work_key,p.created_at,nullif(p.episode,0),
      'post',case when target_id=p.id and target_type='post' then p.body end,p.spoiler_reported,
      r.rating,r.emotion
    from public.miauboxd_community_posts p join actors x on x.actor=p.author_id
    left join public.miauboxd_social_reviews r on r.user_id=p.author_id and r.kind=p.kind and r.catalog_id=p.catalog_id and r.episode=p.episode and not r.moderated
    where not p.moderated
    union all
    select r.id,r.user_id,r.work_key,r.published_at,nullif(r.episode,0),
      case when btrim(r.review)<>'' then 'review' else 'rating' end,
      case when target_id=r.id and target_type='review' and btrim(r.review)<>'' then r.review end,
      case when btrim(r.review)<>'' then r.spoiler_reported else false end,r.rating,r.emotion
    from public.miauboxd_social_reviews r join actors x on x.actor=r.user_id
    where not r.moderated and (btrim(r.review)<>'' or r.rating is not null or r.emotion is not null)
  )
  select e.id,e.user_id,e.happened_at,e.episode,e.event_type,
    jsonb_build_object('work_key',w.work_key,'kind',w.kind,'status',w.status,
      'favorite',w.favorite,'title',w.title,'catalog_id',w.catalog_id,'platform',w.platform,
      'feed_rating',e.rating::numeric/2,'feed_emotion',e.emotion),
    jsonb_build_object('username',p.username,'avatar',p.avatar),e.body,e.spoiler_reported
  from events e join public.miauboxd_social_works w
    on w.user_id=e.user_id and w.work_key=e.work_key
  join public.miauboxd_social_profiles p on p.user_id=e.user_id
  where auth.uid() is not null and not p.moderated
    and (target_id is null or (e.id=target_id and e.event_type=target_type))
  order by e.happened_at desc nulls last,e.event_type,e.id
  offset greatest(0,coalesce(page_offset,0))
  limit least(20,greatest(1,coalesce(page_limit,20)));
$fn$;
revoke all on function public.miauboxd_social_feed_v2(boolean,integer,integer,uuid,text) from public,anon,authenticated;
grant execute on function public.miauboxd_social_feed_v2(boolean,integer,integer,uuid,text) to authenticated;
commit;
