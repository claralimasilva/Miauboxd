-- Batch 55.5: independent post interactions. All access inherits post visibility.
begin;
create table public.miauboxd_community_replies (
 id uuid primary key,
 post_id uuid not null references public.miauboxd_community_posts(id) on delete cascade,
 author_id uuid not null default auth.uid() references public.miauboxd_social_profiles(user_id) on delete cascade,
 body text not null check(char_length(btrim(body)) between 1 and 1000),
 created_at timestamptz not null default now(),
 edited_at timestamptz
);
create index community_replies_page on public.miauboxd_community_replies(post_id,created_at,id);
create index community_replies_author on public.miauboxd_community_replies(author_id,created_at);
alter table public.miauboxd_community_replies enable row level security;
revoke all on public.miauboxd_community_replies from public,anon,authenticated;
grant select,delete on public.miauboxd_community_replies to authenticated;
grant insert(id,post_id,body),update(body) on public.miauboxd_community_replies to authenticated;
create policy community_replies_read on public.miauboxd_community_replies for select to authenticated
using (exists(select 1 from public.miauboxd_community_posts p where p.id=post_id and not p.moderated)
 and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=author_id and not p.moderated));
create policy community_replies_insert on public.miauboxd_community_replies for insert to authenticated
with check(author_id=(select auth.uid())
 and exists(select 1 from public.miauboxd_community_posts p where p.id=post_id and not p.moderated)
 and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=author_id and not p.moderated));
create policy community_replies_update on public.miauboxd_community_replies for update to authenticated
using(author_id=(select auth.uid()))
with check(author_id=(select auth.uid())
 and exists(select 1 from public.miauboxd_community_posts p where p.id=post_id and not p.moderated)
 and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=author_id and not p.moderated));
create policy community_replies_delete on public.miauboxd_community_replies for delete to authenticated
using(author_id=(select auth.uid()));
create trigger community_reply_edited before update of body on public.miauboxd_community_replies
for each row execute function miauboxd_private.mark_community_post_edited();

create function miauboxd_private.guard_community_reply()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 if auth.uid() is distinct from new.author_id then
   raise exception 'Invalid actor' using errcode='42501';
 end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.author_id::text,5505));
 if exists(select 1 from public.miauboxd_community_replies r where r.id=new.id and r.author_id=new.author_id
   and r.post_id=new.post_id and r.body=new.body) then return new; end if;
 if (select count(*) from public.miauboxd_community_replies r
     where r.author_id=new.author_id and r.created_at>now()-interval '1 hour')>=30 then
   raise exception 'Reply limit reached' using errcode='22023';
 end if;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.guard_community_reply() from public,anon,authenticated;
create trigger community_reply_guard before insert on public.miauboxd_community_replies
for each row execute function miauboxd_private.guard_community_reply();

create table public.miauboxd_community_likes (
 actor_id uuid not null default auth.uid() references public.miauboxd_social_profiles(user_id) on delete cascade,
 post_id uuid not null references public.miauboxd_community_posts(id) on delete cascade,
 primary key(actor_id,post_id)
);
create index community_likes_post on public.miauboxd_community_likes(post_id);
alter table public.miauboxd_community_likes enable row level security;
revoke all on public.miauboxd_community_likes from public,anon,authenticated;
grant select,delete on public.miauboxd_community_likes to authenticated;
grant insert(post_id) on public.miauboxd_community_likes to authenticated;
create policy community_likes_read on public.miauboxd_community_likes for select to authenticated
using(exists(select 1 from public.miauboxd_community_posts p where p.id=post_id and not p.moderated)
 and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=actor_id and not p.moderated));
create policy community_likes_insert on public.miauboxd_community_likes for insert to authenticated
with check(actor_id=(select auth.uid())
 and exists(select 1 from public.miauboxd_community_posts p where p.id=post_id and not p.moderated)
 and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=actor_id and not p.moderated));
create policy community_likes_delete on public.miauboxd_community_likes for delete to authenticated
using(actor_id=(select auth.uid()));
create function public.miauboxd_community_interaction_summary(targets uuid[])
returns table(post_id uuid,likes bigint,liked boolean,replies bigint)
language sql stable security invoker set search_path=''
as $fn$
 select p.id,
 (select count(*) from public.miauboxd_community_likes l where l.post_id=p.id),
 exists(select 1 from public.miauboxd_community_likes l where l.post_id=p.id and l.actor_id=auth.uid()),
 (select count(*) from public.miauboxd_community_replies r where r.post_id=p.id)
 from public.miauboxd_community_posts p
 where p.id=any(targets) and cardinality(targets)<=21 and not p.moderated;
$fn$;
revoke all on function public.miauboxd_community_interaction_summary(uuid[]) from public,anon,authenticated;
grant execute on function public.miauboxd_community_interaction_summary(uuid[]) to authenticated;
commit;
