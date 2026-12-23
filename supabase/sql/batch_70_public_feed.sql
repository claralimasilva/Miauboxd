-- Batch 70: community feed for Discover (issue #181).
-- Read only and SECURITY INVOKER: every existing RLS policy still decides what
-- the caller can see (blocks, moderation, hidden works, private posts, sharing
-- preferences and the books client guard). On top of that, only authors whose
-- profile is public right now are listed, even for their accepted followers.
-- Status and episode activity is NOT here: its policy only allows followers.
begin;

create index if not exists miauboxd_reviews_public_feed
  on public.miauboxd_social_reviews(published_at desc,id desc)
  where published_at is not null and not moderated;
create index if not exists miauboxd_posts_public_feed
  on public.miauboxd_community_posts(created_at desc,id desc)
  where not moderated and not is_private;

create or replace function public.miauboxd_public_feed_v1(
  work_kind smallint default null,
  before_at timestamptz default null, before_id uuid default null,
  page_limit integer default 20,
  target_id uuid default null, target_type text default null
)
returns table(id uuid,user_id uuid,happened_at timestamptz,episode integer,
  event_type text,work jsonb,author jsonb,body text,spoiler_reported boolean)
language sql stable security invoker set search_path=''
as $fn$
  with size as (select least(20,greatest(1,coalesce(page_limit,20))) as n),
  events as (
    (select p.id,p.author_id as user_id,p.work_key,p.created_at as happened_at,
      nullif(p.episode,0) as episode,'post'::text as event_type,
      case when target_id=p.id then p.body end as body,p.spoiler_reported,
      null::smallint as rating,null::smallint as emotion
    from public.miauboxd_community_posts p
    join public.miauboxd_social_profiles a on a.user_id=p.author_id
      and not a.is_private and not a.moderated
    join public.miauboxd_social_works w on w.user_id=p.author_id and w.work_key=p.work_key
    where auth.uid() is not null and p.author_id<>auth.uid()
      and not p.moderated and not p.is_private
      and not miauboxd_private.is_blocked(p.author_id)
      and (work_kind is null or p.kind=work_kind)
      and (before_at is null or (p.created_at,p.id)<
        (before_at,coalesce(before_id,'00000000-0000-0000-0000-000000000000'::uuid)))
      and (target_id is null or (p.id=target_id and target_type='post'))
    order by p.created_at desc,p.id desc limit (select n from size))
    union all
    (select r.id,r.user_id,r.work_key,r.published_at,nullif(r.episode,0),
      case when btrim(r.review)<>'' then 'review' else 'rating' end,
      case when target_id=r.id and btrim(r.review)<>'' then r.review end,
      btrim(r.review)<>'' and r.spoiler_reported,r.rating,r.emotion
    from public.miauboxd_social_reviews r
    join public.miauboxd_social_profiles a on a.user_id=r.user_id
      and not a.is_private and not a.moderated
    join public.miauboxd_social_works w on w.user_id=r.user_id and w.work_key=r.work_key
    where auth.uid() is not null and r.user_id<>auth.uid()
      and r.published_at is not null and not r.moderated
      and not miauboxd_private.is_blocked(r.user_id)
      and (btrim(r.review)<>'' or r.rating is not null or r.emotion is not null)
      and (work_kind is null or r.kind=work_kind)
      and (before_at is null or (r.published_at,r.id)<
        (before_at,coalesce(before_id,'00000000-0000-0000-0000-000000000000'::uuid)))
      and (target_id is null or (r.id=target_id and target_type=
        case when btrim(r.review)<>'' then 'review' else 'rating' end))
    order by r.published_at desc,r.id desc limit (select n from size))
  )
  select e.id,e.user_id,e.happened_at,e.episode,e.event_type,
    jsonb_build_object('work_key',w.work_key,'kind',w.kind,'status',w.status,
      'favorite',w.favorite,'title',w.title,'catalog_id',w.catalog_id,'platform',w.platform,
      'feed_rating',e.rating::numeric/2,'feed_emotion',e.emotion),
    jsonb_build_object('username',a.username,'avatar',a.avatar),e.body,e.spoiler_reported
  from events e
  join public.miauboxd_social_works w on w.user_id=e.user_id and w.work_key=e.work_key
  join public.miauboxd_social_profiles a on a.user_id=e.user_id
  order by e.happened_at desc,e.id desc
  limit (select n from size);
$fn$;
revoke all on function public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text)
  from public,anon,authenticated;
grant execute on function public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text)
  to authenticated;

commit;
