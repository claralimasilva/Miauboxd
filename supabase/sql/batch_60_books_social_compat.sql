-- Clients built before books must not receive kind=4 or clear that part
-- of a newer device's social projection. Capability is not authorization:
-- all original privacy, moderation, ownership and revision rules still apply.
begin;

create function miauboxd_private.books_client()
returns boolean language sql stable security invoker set search_path=''
as $$
  select coalesce(
    (nullif(current_setting('request.headers', true), '')::jsonb ->> 'x-client-info') = 'miauboxd-books-v1',
    false
  );
$$;
revoke all on function miauboxd_private.books_client() from public,anon,authenticated;
grant execute on function miauboxd_private.books_client() to authenticated;

create policy miauboxd_works_client_kind on public.miauboxd_social_works
as restrictive for all to authenticated
using (kind<>4 or (select miauboxd_private.books_client()))
with check (kind<>4 or (select miauboxd_private.books_client()));

create policy miauboxd_reviews_client_kind on public.miauboxd_social_reviews
as restrictive for all to authenticated
using (kind<>4 or (select miauboxd_private.books_client()))
with check (kind<>4 or (select miauboxd_private.books_client()));

create policy miauboxd_posts_client_kind on public.miauboxd_community_posts
as restrictive for all to authenticated
using (kind<>4 or (select miauboxd_private.books_client()))
with check (kind<>4 or (select miauboxd_private.books_client()));

-- Feed RPCs use the caller's RLS. Direct legacy activity reads must also
-- omit book rows, even if the viewer already followed the author.
create policy miauboxd_activity_client_kind on public.miauboxd_social_activity
as restrictive for select to authenticated
using ((select miauboxd_private.books_client()) or exists(
  select 1 from public.miauboxd_social_works w
  where w.user_id=miauboxd_social_activity.user_id
    and w.work_key=miauboxd_social_activity.work_key and w.kind<>4
));

-- The revision RPCs run as owner; their mutations need explicit guards in
-- addition to the restrictive client policies.

create or replace function public.miauboxd_social_sync_library(works jsonb)
returns integer language plpgsql security invoker set search_path = ''
as $fn$
declare
  actor uuid := auth.uid();
  changed integer;
begin
  if actor is null then raise exception 'Sharing disabled' using errcode='42501'; end if;
  -- Serialize with profile permission updates without locking FK key shares.
  perform 1 from public.miauboxd_social_profiles p
    where p.user_id=actor and p.share_library for no key update;
  if not found then raise exception 'Sharing disabled' using errcode='42501'; end if;
  if jsonb_typeof(works) is distinct from 'array'
     or jsonb_array_length(works)>5000
     or octet_length(works::text)>2000000 then
    raise exception 'Invalid projection' using errcode='22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(actor::text, 513));
  delete from public.miauboxd_social_works w
    where w.user_id=actor and (w.kind<>4 or miauboxd_private.books_client()) and (
      not exists(select 1 from jsonb_array_elements(works) x where x->>'work_key'=w.work_key)
      or not miauboxd_private.can_share_work(actor,w.work_key,'library')
    );
  insert into public.miauboxd_social_works(work_key,kind,status,favorite,title,catalog_id,platform)
    select x.work_key,x.kind,x.status,x.favorite,x.title,x.catalog_id,x.platform
    from jsonb_to_recordset(works) as x(
      work_key text, kind smallint, status smallint, favorite boolean,
      title text, catalog_id text, platform smallint
    )
    where (x.kind<>4 or miauboxd_private.books_client())
      and miauboxd_private.can_share_work(actor,x.work_key,'library')
    on conflict(user_id,work_key) do update set
      kind=excluded.kind,status=excluded.status,favorite=excluded.favorite,
      title=excluded.title,catalog_id=excluded.catalog_id,platform=excluded.platform
    where (miauboxd_social_works.kind<>4 or miauboxd_private.books_client())
      and (miauboxd_social_works.kind,miauboxd_social_works.status,
      miauboxd_social_works.favorite,miauboxd_social_works.title,
      miauboxd_social_works.catalog_id,miauboxd_social_works.platform)
      is distinct from (excluded.kind,excluded.status,excluded.favorite,
        excluded.title,excluded.catalog_id,excluded.platform);
  get diagnostics changed = row_count;
  delete from public.miauboxd_social_activity
    where user_id=actor and happened_at <= now()-interval '30 days';
  return changed;
end;
$fn$;

create or replace function miauboxd_private.sync_reviews_latest(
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
    where p.user_id=actor and p.share_library and not p.moderated for no key update;
  if not found then raise exception 'Sharing disabled' using errcode='42501'; end if;
  select source_revision into previous from miauboxd_private.library_revision where user_id=actor;
  result:=miauboxd_private.sync_library_latest(expected,request_id,modified_at,works,progress_rows);
  if (result->>'applied')::boolean is distinct from true or previous=request_id then return result; end if;

  delete from public.miauboxd_social_reviews r where r.user_id=actor and
    (r.kind<>4 or miauboxd_private.books_client()) and
    (not miauboxd_private.can_share_work(actor,r.work_key,'reviews') or
     not exists(select 1 from jsonb_to_recordset(reviews) x(kind smallint,catalog_id text,episode integer)
       where (x.kind,x.catalog_id,x.episode)=(r.kind,r.catalog_id,r.episode)));
  insert into public.miauboxd_social_reviews(user_id,work_key,kind,catalog_id,episode,rating,review,emotion)
    select actor,x.work_key,x.kind,x.catalog_id,x.episode,x.rating,x.review,x.emotion
    from jsonb_to_recordset(reviews) x(work_key text,kind smallint,catalog_id text,episode integer,rating smallint,review text,emotion smallint)
    join public.miauboxd_social_works w on w.user_id=actor and w.work_key=x.work_key
      and w.kind=x.kind and w.catalog_id=x.catalog_id
    where (x.kind<>4 or miauboxd_private.books_client())
      and miauboxd_private.can_share_work(actor,x.work_key,'reviews')
    on conflict(user_id,kind,catalog_id,episode) do update set
      work_key=excluded.work_key,rating=excluded.rating,review=excluded.review,emotion=excluded.emotion
    where (miauboxd_social_reviews.work_key,miauboxd_social_reviews.rating,miauboxd_social_reviews.review,miauboxd_social_reviews.emotion)
       is distinct from (excluded.work_key,excluded.rating,excluded.review,excluded.emotion);
  return result;
end;
$fn$;

create or replace function miauboxd_private.withdraw_reviews(keys jsonb,changed_at timestamptz)
returns boolean language plpgsql security definer set search_path=''
as $fn$
declare caller uuid:=auth.uid(); previous miauboxd_private.library_revision%rowtype; removed integer;
begin
 if caller is null then raise exception 'Invalid actor' using errcode='42501'; end if;
 if changed_at is null or changed_at<'1970-01-01'::timestamptz or changed_at>now()+interval '5 minutes'
   or jsonb_typeof(keys) is distinct from 'array' or jsonb_array_length(keys)>10000 or octet_length(keys::text)>1000000 then
   raise exception 'Invalid withdrawal' using errcode='22023'; end if;
 perform 1 from public.miauboxd_social_profiles p where p.user_id=caller for no key update;
 if not found then return true; end if;
 select * into previous from miauboxd_private.library_revision r where r.user_id=caller;
 if not found then return true; end if;
 if changed_at<previous.source_modified_at then return false; end if;
 delete from public.miauboxd_social_reviews r where r.user_id=caller
 and (r.kind<>4 or miauboxd_private.books_client())
 and exists(select 1 from jsonb_to_recordset(keys) k(kind smallint,catalog_id text,episode integer)
 where (k.kind,k.catalog_id,k.episode)=(r.kind,r.catalog_id,r.episode));
 get diagnostics removed=row_count;
 if removed>0 then
   update miauboxd_private.library_revision r set source_modified_at=greatest(r.source_modified_at,changed_at),
     revision=gen_random_uuid() where r.user_id=caller;
 end if;
 return true;
end;
$fn$;

commit;
