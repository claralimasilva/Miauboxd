-- Reuse community post ownership, visibility, moderation and interaction policies.
-- Existing posts remain publications. Quick comments are episode-scoped.
begin;
alter table public.miauboxd_community_posts
 add column if not exists is_episode_comment boolean not null default false;
alter table public.miauboxd_community_posts
 add constraint miauboxd_episode_comment_scope check (
 not is_episode_comment or (kind in (0,2) and episode > 0 and char_length(body)<=500)
 );
grant insert(is_episode_comment) on public.miauboxd_community_posts to authenticated;
create index if not exists miauboxd_community_posts_type_feed
 on public.miauboxd_community_posts(kind,catalog_id,episode,is_episode_comment,created_at desc,id desc);
commit;
