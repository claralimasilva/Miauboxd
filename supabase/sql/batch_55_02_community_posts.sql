-- Batch 55.2: independent community publications.
-- Ratings and emotions remain in the permission-scoped review projection.
-- Do not copy evaluation metadata into a post; later feed queries join
-- only the currently authorized review for its author and catalog identity.
begin;

create table public.miauboxd_community_posts (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null default auth.uid()
    references public.miauboxd_social_profiles(user_id) on delete cascade,
  work_key text not null check(work_key ~ '^[0-9a-f]{64}$'),
  kind smallint not null check(kind between 0 and 3),
  catalog_id text not null check(char_length(catalog_id) between 1 and 80),
  episode integer not null default 0 check(episode between 0 and 100000),
  body text not null check(char_length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  moderated boolean not null default false,
  foreign key(author_id,work_key)
    references public.miauboxd_social_works(user_id,work_key) on delete cascade,
  check(episode=0 or kind in (0,2))
);
create index miauboxd_community_posts_feed
  on public.miauboxd_community_posts(kind,catalog_id,episode,created_at desc,id desc);
create index miauboxd_community_posts_author
  on public.miauboxd_community_posts(author_id,created_at desc);
create index miauboxd_community_posts_work
  on public.miauboxd_community_posts(author_id,work_key);

alter table public.miauboxd_community_posts enable row level security;
revoke all on public.miauboxd_community_posts from public,anon,authenticated;
grant select,delete on public.miauboxd_community_posts to authenticated;
grant insert(id,work_key,kind,catalog_id,episode,body),
  update(body) on public.miauboxd_community_posts to authenticated;

-- Visibility must be reauthorized against current work and profile settings.
create policy community_posts_read on public.miauboxd_community_posts
for select to authenticated using (
  author_id=(select auth.uid())
  or (
    not moderated
    and miauboxd_private.can_share_work(author_id,work_key,'reviews')
    and exists(
      select 1 from public.miauboxd_social_works w
      where w.user_id=author_id
        and w.work_key=miauboxd_community_posts.work_key
        and w.kind=miauboxd_community_posts.kind
        and w.catalog_id=miauboxd_community_posts.catalog_id
    )
    and exists(select 1 from public.miauboxd_social_profiles p
      where p.user_id=author_id and not p.moderated)
  )
);
create policy community_posts_insert on public.miauboxd_community_posts
for insert to authenticated with check (
  author_id=(select auth.uid())
  and not moderated
  and miauboxd_private.can_share_work(author_id,work_key,'reviews')
  and exists(
    select 1 from public.miauboxd_social_works w
    where w.user_id=author_id
      and w.work_key=miauboxd_community_posts.work_key
      and w.kind=miauboxd_community_posts.kind
      and w.catalog_id=miauboxd_community_posts.catalog_id
  )
);
create policy community_posts_update on public.miauboxd_community_posts
for update to authenticated using (
  author_id=(select auth.uid()) and not moderated
) with check (
  author_id=(select auth.uid()) and not moderated
  and miauboxd_private.can_share_work(author_id,work_key,'reviews')
  and exists(
    select 1 from public.miauboxd_social_works w
    where w.user_id=author_id
      and w.work_key=miauboxd_community_posts.work_key
      and w.kind=miauboxd_community_posts.kind
      and w.catalog_id=miauboxd_community_posts.catalog_id
  )
);
create policy community_posts_delete on public.miauboxd_community_posts
for delete to authenticated using (author_id=(select auth.uid()));

-- Timestamp is server controlled and identity cannot be edited by clients.
create function miauboxd_private.mark_community_post_edited()
returns trigger language plpgsql security invoker set search_path=''
as $fn$
begin
  if new.body is distinct from old.body then
    new.edited_at:=clock_timestamp();
  end if;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.mark_community_post_edited() from public,anon,authenticated;
create trigger community_post_edited before update of body
  on public.miauboxd_community_posts for each row
  execute function miauboxd_private.mark_community_post_edited();

-- A bounded, serialized insert guard counts all of the caller's posts,
-- including those hidden from other viewers. The function is trigger-only.
create function miauboxd_private.guard_community_post()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
  if auth.uid() is distinct from new.author_id then
    raise exception 'Invalid actor' using errcode='42501';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(new.author_id::text,5502));
  if (select count(*) from public.miauboxd_community_posts p
      where p.author_id=new.author_id and p.created_at>now()-interval '1 hour')>=30 then
    raise exception 'Post limit reached' using errcode='22023';
  end if;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.guard_community_post() from public,anon,authenticated;
create trigger community_post_guard before insert
  on public.miauboxd_community_posts for each row
  execute function miauboxd_private.guard_community_post();

commit;
