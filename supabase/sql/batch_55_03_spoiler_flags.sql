-- Batch 55: community spoiler flags. A flag is a warning, not deletion.
begin;
alter table public.miauboxd_community_posts
 add column spoiler_reported boolean not null default false;
alter table public.miauboxd_social_reviews
 add column spoiler_reported boolean not null default false;

create table public.miauboxd_community_spoiler_flags (
 id uuid primary key default gen_random_uuid(),
 reporter uuid not null default auth.uid()
   references public.miauboxd_social_profiles(user_id) on delete cascade,
 post_id uuid references public.miauboxd_community_posts(id) on delete cascade,
 review_id uuid references public.miauboxd_social_reviews(id) on delete cascade,
 created_at timestamptz not null default now(),
 check ((post_id is not null) <> (review_id is not null)),
 unique(reporter,post_id),
 unique(reporter,review_id)
);
create index community_spoiler_flags_reporter on public.miauboxd_community_spoiler_flags(reporter,created_at);
alter table public.miauboxd_community_spoiler_flags enable row level security;
revoke all on public.miauboxd_community_spoiler_flags from public,anon,authenticated;
grant select on public.miauboxd_community_spoiler_flags to authenticated;
grant insert(post_id,review_id) on public.miauboxd_community_spoiler_flags to authenticated;
create policy community_spoiler_own on public.miauboxd_community_spoiler_flags
 for select to authenticated using(reporter=(select auth.uid()));
create policy community_spoiler_submit on public.miauboxd_community_spoiler_flags
 for insert to authenticated with check(
 reporter=(select auth.uid())
 and exists(select 1 from public.miauboxd_social_profiles p
   where p.user_id=reporter and not p.moderated)
 and (
   (post_id is not null and exists(
     select 1 from public.miauboxd_community_posts p
     where p.id=post_id and p.author_id<>reporter and not p.moderated))
   or (review_id is not null and exists(
     select 1 from public.miauboxd_social_reviews r
     where r.id=review_id and r.user_id<>reporter))
 )
);
create function miauboxd_private.apply_community_spoiler_flag()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 if auth.uid() is distinct from new.reporter then
   raise exception 'Invalid actor' using errcode='42501';
 end if;
 perform pg_catalog.pg_advisory_xact_lock(
   pg_catalog.hashtextextended(new.reporter::text,5503));
 if (select count(*) from public.miauboxd_community_spoiler_flags f
     where f.reporter=new.reporter and f.created_at>now()-interval '1 day')>20 then
   raise exception 'Spoiler report limit reached' using errcode='22023';
 end if;
 if new.post_id is not null then
   update public.miauboxd_community_posts
     set spoiler_reported=true where id=new.post_id and author_id<>new.reporter;
 else
   update public.miauboxd_social_reviews
     set spoiler_reported=true where id=new.review_id and user_id<>new.reporter;
 end if;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.apply_community_spoiler_flag() from public,anon,authenticated;
create trigger community_spoiler_flag_applied after insert
 on public.miauboxd_community_spoiler_flags for each row
 execute function miauboxd_private.apply_community_spoiler_flag();

-- A legacy spoiler report also marks the affected review.
create function miauboxd_private.apply_legacy_review_spoiler()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 if new.scope=0 and new.reason=3 and new.reporter=auth.uid() then
   update public.miauboxd_social_reviews set spoiler_reported=true
   where id=new.target and user_id<>new.reporter;
 end if;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.apply_legacy_review_spoiler() from public,anon,authenticated;
create trigger legacy_review_spoiler_applied after insert on public.miauboxd_social_reports
 for each row execute function miauboxd_private.apply_legacy_review_spoiler();
update public.miauboxd_social_reviews r set spoiler_reported=true
 where exists(select 1 from public.miauboxd_social_reports f
   where f.scope=0 and f.reason=3 and f.target=r.id and f.state<>2);
commit;
