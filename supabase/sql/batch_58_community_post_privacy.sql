-- Independent privacy flag. Existing posts remain unchanged and public
-- subject to their existing profile/work permission policies.
begin;
alter table public.miauboxd_community_posts
 add column if not exists is_private boolean not null default false;
grant insert(is_private), update(is_private) on public.miauboxd_community_posts to authenticated;
drop policy if exists community_post_private_visibility on public.miauboxd_community_posts;
create policy community_post_private_visibility on public.miauboxd_community_posts
 as restrictive for select to authenticated
 using (not is_private or author_id=(select auth.uid()));
-- All public reply/like reads inherit the root post RLS.
-- For notification jobs running as service_role, explicitly reject private roots.
create or replace function miauboxd_private.community_notice_visible(root uuid, child uuid, dest uuid, sender uuid)
returns boolean language sql stable security invoker set search_path='' as $fn$
 select exists(
   select 1 from public.miauboxd_community_posts c
   join public.miauboxd_social_profiles p on p.user_id=c.author_id and not p.moderated and p.share_library and p.share_reviews
   join public.miauboxd_social_works w on w.user_id=c.author_id and w.work_key=c.work_key and w.kind=c.kind and w.catalog_id=c.catalog_id
   join public.miauboxd_social_profiles d on d.user_id=dest and not d.moderated and d.notify_social
   join public.miauboxd_social_profiles a on a.user_id=sender and not a.moderated
   where c.id=root and not c.moderated and not c.is_private and dest<>sender
     and (not p.is_private or p.user_id=dest or exists(select 1 from public.miauboxd_social_follows f
        where f.follower_id=dest and f.followed_id=p.user_id and f.accepted))
     and (a.discoverable or not a.is_private or exists(select 1 from public.miauboxd_social_follows f
        where (f.follower_id=dest and f.followed_id=sender) or (f.follower_id=sender and f.followed_id=dest)))
     and not exists(select 1 from public.miauboxd_social_hidden_works h where h.user_id=c.author_id and h.work_key=c.work_key)
     and not exists(select 1 from public.miauboxd_social_blocks b where
        (b.blocker_id=dest and b.blocked_id in(c.author_id,sender)) or
        (b.blocked_id=dest and b.blocker_id in(c.author_id,sender)))
     and (child is null or exists(select 1 from public.miauboxd_community_replies r
        where r.id=child and r.post_id=root and r.author_id=sender))
 );
$fn$;

drop policy if exists community_notice_private_root on public.miauboxd_social_notifications;
create policy community_notice_private_root on public.miauboxd_social_notifications
 as restrictive for select to authenticated using (
 post_id is null or exists(select 1 from public.miauboxd_community_posts p
 where p.id=post_id and not p.is_private)
 );
commit;
