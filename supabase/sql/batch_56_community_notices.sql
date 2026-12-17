-- Canonical inbox for independent community posts; no backfill and no text copied.
begin;
alter table public.miauboxd_social_notifications
 add column post_id uuid references public.miauboxd_community_posts(id) on delete cascade,
 add column post_reply uuid references public.miauboxd_community_replies(id) on delete cascade,
 add constraint community_notice_root check(post_id is null or (review_id is null and activity_id is null and kind between 3 and 5)),
 add constraint community_notice_child check(post_reply is null or post_id is not null);
alter table public.miauboxd_social_notifications
 drop constraint miauboxd_social_notifications_recipient_actor_kind_review_i_key;
alter table public.miauboxd_social_notifications add constraint miauboxd_notice_identity
 unique nulls not distinct(recipient,actor,kind,review_id,activity_id,review_reply,activity_reply,post_id,post_reply);
create index community_notice_post_idx on public.miauboxd_social_notifications(post_id) where post_id is not null;
create index community_notice_reply_idx on public.miauboxd_social_notifications(post_reply) where post_reply is not null;
-- Existing inbox RLS and OAuth restrictions remain in effect.
create policy community_notice_visibility on public.miauboxd_social_notifications as restrictive
 for select to authenticated using(
  (post_id is null or exists(select 1 from public.miauboxd_community_posts p
   join public.miauboxd_social_works w on w.user_id=p.author_id and w.work_key=p.work_key
     and w.kind=p.kind and w.catalog_id=p.catalog_id
   where p.id=post_id and not p.moderated
     and miauboxd_private.can_share_work(p.author_id,p.work_key,'reviews')))
  and (post_reply is null or exists(select 1 from public.miauboxd_community_replies r
    where r.id=post_reply and r.post_id=miauboxd_social_notifications.post_id and r.author_id=actor))
 );

-- Service/trigger checks must use the recipient explicitly rather than the
-- writer's auth.uid(). No public execute privilege.
create function miauboxd_private.community_notice_visible(root uuid, child uuid, dest uuid, sender uuid)
returns boolean language sql stable security invoker set search_path='' as $fn$
 select exists(
   select 1 from public.miauboxd_community_posts c
   join public.miauboxd_social_profiles p on p.user_id=c.author_id and not p.moderated and p.share_library and p.share_reviews
   join public.miauboxd_social_works w on w.user_id=c.author_id and w.work_key=c.work_key and w.kind=c.kind and w.catalog_id=c.catalog_id
   join public.miauboxd_social_profiles d on d.user_id=dest and not d.moderated and d.notify_social
   join public.miauboxd_social_profiles a on a.user_id=sender and not a.moderated
   where c.id=root and not c.moderated and dest<>sender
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
revoke all on function miauboxd_private.community_notice_visible(uuid,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function miauboxd_private.community_notice_visible(uuid,uuid,uuid,uuid) to service_role;

create function miauboxd_private.emit_community_notice(dest uuid,sender uuid,notice_kind smallint,root uuid,child uuid)
returns void language plpgsql security definer set search_path='' as $fn$
begin
 if sender is distinct from auth.uid() or dest is null or dest=sender or notice_kind not in(3,4,5)
   or not miauboxd_private.community_notice_visible(root,child,dest,sender) then return; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(dest::text,515));
 insert into public.miauboxd_social_notifications(recipient,actor,kind,post_id,post_reply)
 values(dest,sender,notice_kind,root,child) on conflict do nothing;
 delete from public.miauboxd_social_notifications n where n.recipient=dest and
   (n.created_at<=now()-interval '30 days' or n.id in (
      select x.id from public.miauboxd_social_notifications x where x.recipient=dest order by x.created_at desc,x.id desc offset 200));
end $fn$;
revoke all on function miauboxd_private.emit_community_notice(uuid,uuid,smallint,uuid,uuid) from public,anon,authenticated;

create function miauboxd_private.notify_community_interaction()
returns trigger language plpgsql security definer set search_path='' as $fn$
declare sender uuid; dest uuid; root uuid; child uuid; handle text;
begin
 if tg_table_name='miauboxd_community_likes' then
   if tg_op='DELETE' then
     delete from public.miauboxd_social_notifications n where n.post_id=old.post_id and n.actor=old.actor_id and n.kind=3 and n.post_reply is null;
     return old;
   end if;
   sender:=new.actor_id; root:=new.post_id;
   select author_id into dest from public.miauboxd_community_posts where id=root;
   perform miauboxd_private.emit_community_notice(dest,sender,3::smallint,root,null);
   return new;
 end if;
 sender:=new.author_id;
 if sender is distinct from auth.uid() then return new; end if;
 if tg_table_name='miauboxd_community_replies' then
   root:=new.post_id; child:=new.id;
   select author_id into dest from public.miauboxd_community_posts where id=root;
   perform miauboxd_private.emit_community_notice(dest,sender,4::smallint,root,child);
 else root:=new.id; end if;
 for handle in select distinct lower(m[1]) from regexp_matches(new.body,
    '(?<![a-zA-Z0-9_@.])@([a-zA-Z0-9_]{3,24})(?![a-zA-Z0-9_])','g') m limit 10
 loop
   select p.user_id into dest from public.miauboxd_social_profiles p where p.username=handle;
   if child is null or not exists(select 1 from public.miauboxd_community_posts p where p.id=root and p.author_id=dest) then
     perform miauboxd_private.emit_community_notice(dest,sender,5::smallint,root,child);
   end if;
 end loop;
 return new;
end $fn$;
revoke all on function miauboxd_private.notify_community_interaction() from public,anon,authenticated;
create trigger community_notice_like after insert or delete on public.miauboxd_community_likes for each row execute function miauboxd_private.notify_community_interaction();
create trigger community_notice_reply after insert on public.miauboxd_community_replies for each row execute function miauboxd_private.notify_community_interaction();
create trigger community_notice_mention after insert on public.miauboxd_community_posts for each row execute function miauboxd_private.notify_community_interaction();
create or replace function public.miauboxd_android_push_visible(p_notice uuid,p_recipient uuid)
returns boolean language sql stable security invoker set search_path='' as $$
select exists(
  select 1 from public.miauboxd_social_notifications n
  join public.miauboxd_social_profiles p on p.user_id=n.recipient and p.notify_social and not p.moderated
  join public.miauboxd_social_profiles a on a.user_id=n.actor and not a.moderated
  where n.id=p_notice and n.recipient=p_recipient and not n.seen
    and n.created_at>now()-interval '30 minutes'
    and (a.discoverable or not a.is_private or exists(
      select 1 from public.miauboxd_social_follows f where
        (f.follower_id=a.user_id and f.followed_id=n.recipient) or
        (f.followed_id=a.user_id and f.follower_id=n.recipient)))
    and not exists(select 1 from public.miauboxd_social_blocks b where
      (b.blocker_id=n.actor and b.blocked_id=n.recipient) or
      (b.blocker_id=n.recipient and b.blocked_id=n.actor))
    and (n.kind>2 or exists(select 1 from public.miauboxd_social_follows f where
      (n.kind=0 and f.follower_id=n.actor and f.followed_id=n.recipient and not f.accepted)
      or (n.kind=1 and f.follower_id=n.actor and f.followed_id=n.recipient and f.accepted)
      or (n.kind=2 and f.follower_id=n.recipient and f.followed_id=n.actor and f.accepted)))
    and (n.review_id is null or exists(
      select 1 from public.miauboxd_social_reviews r
      join public.miauboxd_social_profiles owner on owner.user_id=r.user_id
      where r.id=n.review_id and not r.moderated and not owner.moderated
        and owner.share_library and owner.share_reviews
        and (not owner.is_private or owner.user_id=n.recipient or exists(
          select 1 from public.miauboxd_social_follows f where f.follower_id=n.recipient and f.followed_id=owner.user_id and f.accepted))
        and not exists(select 1 from public.miauboxd_social_hidden_works h where h.user_id=r.user_id and h.work_key=r.work_key)
        and not exists(select 1 from public.miauboxd_social_blocks b where
          (b.blocker_id=r.user_id and b.blocked_id=n.recipient) or (b.blocker_id=n.recipient and b.blocked_id=r.user_id))))
    and (n.activity_id is null or exists(
      select 1 from public.miauboxd_social_activity r
      join public.miauboxd_social_profiles owner on owner.user_id=r.user_id
      where r.id=n.activity_id and not r.moderated and not owner.moderated
        and owner.share_library and owner.share_activity
        and (not owner.is_private or owner.user_id=n.recipient or exists(
          select 1 from public.miauboxd_social_follows f where f.follower_id=n.recipient and f.followed_id=owner.user_id and f.accepted))
        and not exists(select 1 from public.miauboxd_social_hidden_works h where h.user_id=r.user_id and h.work_key=r.work_key)
        and not exists(select 1 from public.miauboxd_social_blocks b where
          (b.blocker_id=r.user_id and b.blocked_id=n.recipient) or (b.blocker_id=n.recipient and b.blocked_id=r.user_id))))
    and (n.post_id is null or miauboxd_private.community_notice_visible(n.post_id,n.post_reply,n.recipient,n.actor))
    and (n.review_reply is null or exists(select 1 from public.miauboxd_social_replies r where r.id=n.review_reply and not r.moderated))
    and (n.activity_reply is null or exists(select 1 from public.miauboxd_social_activity_replies r where r.id=n.activity_reply and not r.moderated))
);
$$;
revoke all on function public.miauboxd_android_push_visible(uuid,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_android_push_visible(uuid,uuid) to service_role;


commit;
