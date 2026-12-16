-- 51.4a: compact, permission-scoped reviews. No persisted averages or images.
begin;
create table public.miauboxd_social_reviews (
  user_id uuid not null,
  work_key text not null,
  kind smallint not null check(kind between 0 and 3),
  catalog_id text not null check(char_length(catalog_id) between 1 and 80),
  episode integer not null default 0 check(episode between 0 and 100000),
  rating smallint check(rating between 1 and 10),
  review text not null default '' check(char_length(review)<=2000),
  emotion smallint check(emotion between 0 and 5),
  primary key(user_id,kind,catalog_id,episode),
  foreign key(user_id,work_key) references public.miauboxd_social_works(user_id,work_key) on delete cascade,
  check(episode=0 or kind in (0,2)),
  check(episode<>0 or emotion is null),
  check(rating is not null or review<>'' or emotion is not null)
);
create index miauboxd_reviews_catalog on public.miauboxd_social_reviews(kind,catalog_id,episode,user_id);
create index miauboxd_reviews_work on public.miauboxd_social_reviews(user_id,work_key);
alter table public.miauboxd_social_reviews enable row level security;
revoke all on public.miauboxd_social_reviews from public,anon,authenticated;
grant select on public.miauboxd_social_reviews to authenticated;
create policy miauboxd_reviews_read on public.miauboxd_social_reviews for select to authenticated
  using (miauboxd_private.can_share_work(user_id,work_key,'reviews')
    and exists(select 1 from public.miauboxd_social_profiles p
      where p.user_id=miauboxd_social_reviews.user_id));

create function miauboxd_private.sync_reviews_latest(
  expected uuid, request_id uuid, modified_at timestamptz, works jsonb,
  progress_rows jsonb, reviews jsonb
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare actor uuid:=auth.uid(); result jsonb; previous uuid;
begin
  if actor is null then raise exception 'Invalid actor' using errcode='42501'; end if;
  if jsonb_typeof(reviews) is distinct from 'array' or jsonb_array_length(reviews)>10000
    or octet_length(reviews::text)>2000000 then
    raise exception 'Invalid reviews' using errcode='22023'; end if;
  perform 1 from public.miauboxd_social_profiles p
    where p.user_id=actor and p.share_library for no key update;
  if not found then raise exception 'Sharing disabled' using errcode='42501'; end if;
  select source_revision into previous from miauboxd_private.library_revision where user_id=actor;
  result:=miauboxd_private.sync_library_latest(expected,request_id,modified_at,works,progress_rows);
  if (result->>'applied')::boolean is distinct from true or previous=request_id then return result; end if;

  delete from public.miauboxd_social_reviews r where r.user_id=actor and
    (not miauboxd_private.can_share_work(actor,r.work_key,'reviews') or
     not exists(select 1 from jsonb_to_recordset(reviews) x(kind smallint,catalog_id text,episode integer)
       where (x.kind,x.catalog_id,x.episode)=(r.kind,r.catalog_id,r.episode)));
  insert into public.miauboxd_social_reviews(user_id,work_key,kind,catalog_id,episode,rating,review,emotion)
    select actor,x.work_key,x.kind,x.catalog_id,x.episode,x.rating,x.review,x.emotion
    from jsonb_to_recordset(reviews) x(work_key text,kind smallint,catalog_id text,episode integer,rating smallint,review text,emotion smallint)
    join public.miauboxd_social_works w on w.user_id=actor and w.work_key=x.work_key
      and w.kind=x.kind and w.catalog_id=x.catalog_id
    where miauboxd_private.can_share_work(actor,x.work_key,'reviews')
    on conflict(user_id,kind,catalog_id,episode) do update set
      work_key=excluded.work_key,rating=excluded.rating,review=excluded.review,emotion=excluded.emotion
    where (miauboxd_social_reviews.work_key,miauboxd_social_reviews.rating,miauboxd_social_reviews.review,miauboxd_social_reviews.emotion)
       is distinct from (excluded.work_key,excluded.rating,excluded.review,excluded.emotion);
  return result;
end;
$fn$;
revoke all on function miauboxd_private.sync_reviews_latest(uuid,uuid,timestamptz,jsonb,jsonb,jsonb) from public,anon,authenticated;
grant execute on function miauboxd_private.sync_reviews_latest(uuid,uuid,timestamptz,jsonb,jsonb,jsonb) to authenticated;
create function public.miauboxd_social_sync_v5(expected uuid,request_id uuid,modified_at timestamptz,works jsonb,progress_rows jsonb,reviews jsonb)
returns jsonb language sql security invoker set search_path=''
as $fn$ select miauboxd_private.sync_reviews_latest(expected,request_id,modified_at,works,progress_rows,reviews); $fn$;
revoke all on function public.miauboxd_social_sync_v5(uuid,uuid,timestamptz,jsonb,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.miauboxd_social_sync_v5(uuid,uuid,timestamptz,jsonb,jsonb,jsonb) to authenticated;
revoke execute on function public.miauboxd_social_sync_v4(uuid,uuid,timestamptz,jsonb,jsonb) from authenticated;
revoke execute on function miauboxd_private.sync_library_latest(uuid,uuid,timestamptz,jsonb,jsonb) from authenticated;

create function public.miauboxd_social_review_summary(work_kind smallint,work_catalog text,episode_number integer)
returns table(average_rating numeric,rating_count bigint)
language sql stable security invoker set search_path=''
as $fn$
  select avg(r.rating::numeric/2),count(r.rating)
  from public.miauboxd_social_reviews r
  join public.miauboxd_social_profiles p on p.user_id=r.user_id
  where r.kind=work_kind and r.catalog_id=work_catalog and r.episode=episode_number;
$fn$;
revoke all on function public.miauboxd_social_review_summary(smallint,text,integer) from public,anon,authenticated;
grant execute on function public.miauboxd_social_review_summary(smallint,text,integer) to authenticated;

create function miauboxd_private.purge_disabled_reviews()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
  if auth.uid() is distinct from new.user_id then raise exception 'Invalid actor' using errcode='42501'; end if;
  if not new.share_reviews then delete from public.miauboxd_social_reviews where user_id=new.user_id; end if;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.purge_disabled_reviews() from public,anon,authenticated;
create trigger miauboxd_purge_reviews after update of share_reviews on public.miauboxd_social_profiles
  for each row execute function miauboxd_private.purge_disabled_reviews();
commit;
