-- 51.4d: compact opt-in inbox. Store IDs, not copied messages or usernames.
begin;
alter table public.miauboxd_social_profiles add column notify_social boolean not null default false;
grant update(notify_social) on public.miauboxd_social_profiles to authenticated;

create table public.miauboxd_social_notifications (
 id uuid primary key default gen_random_uuid(),
 recipient uuid not null references public.miauboxd_social_profiles(user_id) on delete cascade,
 actor uuid not null references public.miauboxd_social_profiles(user_id) on delete cascade,
 kind smallint not null check(kind between 0 and 5),
 review_id uuid references public.miauboxd_social_reviews(id) on delete cascade,
 activity_id uuid references public.miauboxd_social_activity(id) on delete cascade,
 review_reply uuid references public.miauboxd_social_replies(id) on delete cascade,
 activity_reply uuid references public.miauboxd_social_activity_replies(id) on delete cascade,
 created_at timestamptz not null default now(),
 seen boolean not null default false,
 check(actor<>recipient),
 check(num_nonnulls(review_id,activity_id)<=1),
 check(review_reply is null or review_id is not null),
 check(activity_reply is null or activity_id is not null),
 unique nulls not distinct(recipient,actor,kind,review_id,activity_id,review_reply,activity_reply)
);
create index miauboxd_inbox_page on public.miauboxd_social_notifications(recipient,created_at desc,id desc);
alter table public.miauboxd_social_notifications enable row level security;
revoke all on public.miauboxd_social_notifications from public,anon,authenticated;
grant select,delete on public.miauboxd_social_notifications to authenticated;
grant update(seen) on public.miauboxd_social_notifications to authenticated;
create policy miauboxd_inbox_read on public.miauboxd_social_notifications for select to authenticated
using(recipient=auth.uid() and created_at>now()-interval '30 days'
 and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=actor)
 and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=recipient and p.notify_social)
 and (review_id is null or exists(select 1 from public.miauboxd_social_reviews r where r.id=review_id))
 and (activity_id is null or exists(select 1 from public.miauboxd_social_activity a where a.id=activity_id))
 and (review_reply is null or exists(select 1 from public.miauboxd_social_replies r where r.id=review_reply))
 and (activity_reply is null or exists(select 1 from public.miauboxd_social_activity_replies r where r.id=activity_reply))
 and (kind>2 or exists(select 1 from public.miauboxd_social_follows f where
   (kind=0 and f.follower_id=actor and f.followed_id=recipient and not f.accepted)
   or (kind=1 and f.follower_id=actor and f.followed_id=recipient and f.accepted)
   or (kind=2 and f.follower_id=recipient and f.followed_id=actor and f.accepted))));
create policy miauboxd_inbox_update on public.miauboxd_social_notifications for update to authenticated
using(recipient=auth.uid()) with check(recipient=auth.uid());
create policy miauboxd_inbox_delete on public.miauboxd_social_notifications for delete to authenticated using(recipient=auth.uid());

-- Trigger-only helper; never grant execute to app roles.
create function miauboxd_private.emit_social_notice(dest uuid, sender uuid, notice_kind smallint,
  review_root uuid, activity_root uuid, review_child uuid, activity_child uuid)
returns void language plpgsql security definer set search_path=''
as $fn$
begin
 if sender is distinct from auth.uid() or dest is null or dest=sender
   or miauboxd_private.is_blocked(dest)
   or not exists(select 1 from public.miauboxd_social_profiles p where p.user_id=dest and p.notify_social) then return; end if;
 -- Avoid notifying someone who cannot see the author, or the thread itself.
 if not exists(select 1 from public.miauboxd_social_profiles p where p.user_id=sender
   and (p.discoverable or not p.is_private or exists(select 1 from public.miauboxd_social_follows f
     where (f.follower_id=sender and f.followed_id=dest) or (f.follower_id=dest and f.followed_id=sender)))) then return; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(dest::text,515));
 insert into public.miauboxd_social_notifications(recipient,actor,kind,review_id,activity_id,review_reply,activity_reply)
 values(dest,sender,notice_kind,review_root,activity_root,review_child,activity_child)
 on conflict do nothing;
 delete from public.miauboxd_social_notifications n where n.recipient=dest and
   (n.created_at<=now()-interval '30 days' or n.id in (
     select x.id from public.miauboxd_social_notifications x where x.recipient=dest order by x.created_at desc,x.id desc offset 200));
end;
$fn$;
revoke all on function miauboxd_private.emit_social_notice(uuid,uuid,smallint,uuid,uuid,uuid,uuid) from public,anon,authenticated;

create function miauboxd_private.notify_follow()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 if tg_op='DELETE' then
   delete from public.miauboxd_social_notifications n where n.kind<=2 and
   ((n.actor=old.follower_id and n.recipient=old.followed_id) or
    (n.actor=old.followed_id and n.recipient=old.follower_id));
   return old;
 elsif tg_op='INSERT' then
   perform miauboxd_private.emit_social_notice(new.followed_id,new.follower_id,
      (case when new.accepted then 1 else 0 end)::smallint,null,null,null,null);
 elsif new.accepted and not old.accepted then
   delete from public.miauboxd_social_notifications n where n.kind=0 and n.actor=new.follower_id and n.recipient=new.followed_id;
   perform miauboxd_private.emit_social_notice(new.follower_id,new.followed_id,2::smallint,null,null,null,null);
 end if;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.notify_follow() from public,anon,authenticated;
create trigger miauboxd_notify_follow after insert or update or delete on public.miauboxd_social_follows
for each row execute function miauboxd_private.notify_follow();

create function miauboxd_private.notify_social_interaction()
returns trigger language plpgsql security definer set search_path=''
as $fn$
declare row_data jsonb; root uuid; child uuid; sender uuid; dest uuid;
 is_activity boolean:=tg_table_name like '%activity%';
 is_like boolean:=tg_table_name like '%likes';
 rr uuid; ar uuid; rc uuid; ac uuid; body_text text; handle text;
begin
 row_data:=case when tg_op='DELETE' then to_jsonb(old) else to_jsonb(new) end;
 root:=(row_data->>(case when is_activity then 'activity_id' else 'review_id' end))::uuid;
 if is_like then
   child:=(row_data->>'reply_id')::uuid;
   sender:=(row_data->>'actor_id')::uuid;
 else
   child:=(row_data->>'id')::uuid;
   sender:=(row_data->>'author_id')::uuid;
 end if;
 if is_activity then ar:=root; ac:=child; else rr:=root; rc:=child; end if;
 if tg_op='DELETE' then
   if is_like then
     delete from public.miauboxd_social_notifications n where n.actor=sender and n.kind=3
       and n.review_id is not distinct from rr and n.activity_id is not distinct from ar
       and n.review_reply is not distinct from rc and n.activity_reply is not distinct from ac;
   end if;
   return old;
 end if;
 if sender is distinct from auth.uid() then return new; end if;
 if is_like then
   if is_activity then
     if child is null then select user_id into dest from public.miauboxd_social_activity where id=root;
     else select author_id into dest from public.miauboxd_social_activity_replies where id=child; end if;
   else
     if child is null then select user_id into dest from public.miauboxd_social_reviews where id=root;
     else select author_id into dest from public.miauboxd_social_replies where id=child; end if;
   end if;
   perform miauboxd_private.emit_social_notice(dest,sender,3::smallint,rr,ar,rc,ac);
 else
   dest:=(row_data->>'reply_to')::uuid;
   if tg_op='INSERT' then
     perform miauboxd_private.emit_social_notice(dest,sender,4::smallint,rr,ar,rc,ac);
   end if;
   body_text:=row_data->>'body';
   -- Mention lookup at publication time fixes recipient identity despite rename.
   for handle in select distinct lower(m[1]) from regexp_matches(body_text,
     '(?<![a-zA-Z0-9_@.])@([a-zA-Z0-9_]{3,24})(?![a-zA-Z0-9_])','g') m limit 10
   loop
     select p.user_id into dest from public.miauboxd_social_profiles p where p.username=handle
       and not miauboxd_private.is_blocked(p.user_id)
       and (p.discoverable or not p.is_private or exists(select 1 from public.miauboxd_social_follows f
         where (f.follower_id=sender and f.followed_id=p.user_id) or (f.followed_id=sender and f.follower_id=p.user_id)));
     if dest is distinct from (row_data->>'reply_to')::uuid then
       perform miauboxd_private.emit_social_notice(dest,sender,5::smallint,rr,ar,rc,ac);
     end if;
   end loop;
 end if;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.notify_social_interaction() from public,anon,authenticated;
create trigger miauboxd_notice_review_like after insert or delete on public.miauboxd_social_review_likes for each row execute function miauboxd_private.notify_social_interaction();
create trigger miauboxd_notice_activity_like after insert or delete on public.miauboxd_social_activity_likes for each row execute function miauboxd_private.notify_social_interaction();
create trigger miauboxd_notice_review_reply after insert or update of body on public.miauboxd_social_replies for each row execute function miauboxd_private.notify_social_interaction();
create trigger miauboxd_notice_activity_reply after insert or update of body on public.miauboxd_social_activity_replies for each row execute function miauboxd_private.notify_social_interaction();

create function miauboxd_private.notify_review_mentions()
returns trigger language plpgsql security definer set search_path=''
as $fn$
declare handle text; dest uuid;
begin
 if new.user_id is distinct from auth.uid() or new.review='' then return new; end if;
 for handle in select distinct lower(m[1]) from regexp_matches(new.review,
   '(?<![a-zA-Z0-9_@.])@([a-zA-Z0-9_]{3,24})(?![a-zA-Z0-9_])','g') m limit 10
 loop
   select p.user_id into dest from public.miauboxd_social_profiles p where p.username=handle
     and not miauboxd_private.is_blocked(p.user_id)
     and (p.discoverable or not p.is_private or exists(select 1 from public.miauboxd_social_follows f
       where (f.follower_id=new.user_id and f.followed_id=p.user_id) or (f.followed_id=new.user_id and f.follower_id=p.user_id)));
   perform miauboxd_private.emit_social_notice(dest,new.user_id,5::smallint,new.id,null,null,null);
 end loop;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.notify_review_mentions() from public,anon,authenticated;
create trigger miauboxd_notice_review_mention after insert or update of review on public.miauboxd_social_reviews
for each row execute function miauboxd_private.notify_review_mentions();

create function miauboxd_private.purge_disabled_inbox()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 if new.user_id is distinct from auth.uid() then raise exception 'Invalid actor' using errcode='42501'; end if;
 if not new.notify_social then delete from public.miauboxd_social_notifications where recipient=new.user_id; end if;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.purge_disabled_inbox() from public,anon,authenticated;
create trigger miauboxd_purge_inbox after update of notify_social on public.miauboxd_social_profiles for each row execute function miauboxd_private.purge_disabled_inbox();

-- Mark all only among visible rows, including only the caller's inbox.
create function public.miauboxd_social_mark_notices_read()
returns void language sql security invoker set search_path=''
as $fn$ update public.miauboxd_social_notifications set seen=true where recipient=auth.uid() and not seen; $fn$;
revoke all on function public.miauboxd_social_mark_notices_read() from public,anon,authenticated;
grant execute on function public.miauboxd_social_mark_notices_read() to authenticated;
commit;
