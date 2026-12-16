-- 51.4c: activity interactions are bound to the exact event, not the work.
begin;
alter table public.miauboxd_social_activity add column id uuid not null default gen_random_uuid() unique;
create table public.miauboxd_social_activity_replies (
  id uuid primary key,
  activity_id uuid not null references public.miauboxd_social_activity(id) on delete cascade,
  author_id uuid not null default auth.uid() references public.miauboxd_social_profiles(user_id) on delete cascade,
  reply_to uuid references public.miauboxd_social_profiles(user_id) on delete set null,
  body text not null check(char_length(btrim(body)) between 1 and 1000),
  created_at timestamptz not null default now(),
  unique(activity_id,id)
);
create index miauboxd_activity_replies_page on public.miauboxd_social_activity_replies(activity_id,id);
create index miauboxd_activity_replies_author on public.miauboxd_social_activity_replies(author_id,created_at);
alter table public.miauboxd_social_activity_replies enable row level security;
revoke all on public.miauboxd_social_activity_replies from public,anon,authenticated;
grant select,delete on public.miauboxd_social_activity_replies to authenticated;
grant insert(id,activity_id,reply_to,body),update(body) on public.miauboxd_social_activity_replies to authenticated;
create policy miauboxd_activity_replies_read on public.miauboxd_social_activity_replies for select to authenticated
using (
  exists(select 1 from public.miauboxd_social_activity r where r.id=activity_id)
  and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=author_id)
  and (reply_to is null or exists(select 1 from public.miauboxd_social_profiles p where p.user_id=reply_to))
);
create policy miauboxd_activity_replies_insert on public.miauboxd_social_activity_replies for insert to authenticated
with check(author_id=auth.uid()
  and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=author_id)
  and exists(select 1 from public.miauboxd_social_activity r where r.id=activity_id)
  and (reply_to is null or exists(select 1 from public.miauboxd_social_profiles p where p.user_id=reply_to)));
create policy miauboxd_activity_replies_update on public.miauboxd_social_activity_replies for update to authenticated
using(author_id=auth.uid()) with check(author_id=auth.uid()
  and exists(select 1 from public.miauboxd_social_activity r where r.id=activity_id));
create policy miauboxd_activity_replies_delete on public.miauboxd_social_activity_replies for delete to authenticated using(author_id=auth.uid());

-- A reply target must be the review author or a currently visible participant.
-- Serialize by actor for modest anti-spam limits. No privileged public RPC.
create function miauboxd_private.guard_activity_reply()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
  if auth.uid() is distinct from new.author_id then raise exception 'Invalid actor' using errcode='42501'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.author_id::text,514));
  if exists(select 1 from public.miauboxd_social_activity_replies x where x.id=new.id and x.author_id=new.author_id
      and x.activity_id=new.activity_id and x.reply_to is not distinct from new.reply_to and x.body=new.body) then
    return new;
  end if;
  if new.reply_to is not null and not exists(
    select 1 from public.miauboxd_social_activity r where r.id=new.activity_id and r.user_id=new.reply_to
    union all
    select 1 from public.miauboxd_social_activity_replies x where x.activity_id=new.activity_id and x.author_id=new.reply_to
  ) then raise exception 'Reply target unavailable' using errcode='42501'; end if;
  if (select count(*) from public.miauboxd_social_activity_replies x
      where x.author_id=new.author_id and x.created_at>now()-interval '1 hour')>=30 then
    raise exception 'Reply limit reached' using errcode='22023'; end if;
  if (select count(*) from public.miauboxd_social_activity_replies x where x.author_id=new.author_id)>=1000 then
    raise exception 'Reply storage limit reached' using errcode='22023'; end if;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.guard_activity_reply() from public,anon,authenticated;
create trigger miauboxd_guard_activity_reply before insert on public.miauboxd_social_activity_replies
for each row execute function miauboxd_private.guard_activity_reply();

create table public.miauboxd_social_activity_likes (
  actor_id uuid not null default auth.uid() references public.miauboxd_social_profiles(user_id) on delete cascade,
  activity_id uuid not null references public.miauboxd_social_activity(id) on delete cascade,
  target_id uuid not null,
  reply_id uuid,
  primary key(actor_id,target_id),
  foreign key(activity_id,reply_id) references public.miauboxd_social_activity_replies(activity_id,id) on delete cascade,
  check(target_id=coalesce(reply_id,activity_id))
);
create index miauboxd_activity_likes_target on public.miauboxd_social_activity_likes(activity_id,target_id);
alter table public.miauboxd_social_activity_likes enable row level security;
revoke all on public.miauboxd_social_activity_likes from public,anon,authenticated;
grant select,delete on public.miauboxd_social_activity_likes to authenticated;
grant insert(activity_id,target_id,reply_id) on public.miauboxd_social_activity_likes to authenticated;
create policy miauboxd_activity_likes_read on public.miauboxd_social_activity_likes for select to authenticated
using (exists(select 1 from public.miauboxd_social_activity r where r.id=activity_id)
  and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=actor_id)
  and (reply_id is null or exists(select 1 from public.miauboxd_social_activity_replies x where x.id=reply_id)));
create policy miauboxd_activity_likes_insert on public.miauboxd_social_activity_likes for insert to authenticated
with check(actor_id=auth.uid()
  and exists(select 1 from public.miauboxd_social_activity r where r.id=activity_id)
  and (reply_id is null or exists(select 1 from public.miauboxd_social_activity_replies x where x.id=reply_id)));
create policy miauboxd_activity_likes_delete on public.miauboxd_social_activity_likes for delete to authenticated using(actor_id=auth.uid());

create function public.miauboxd_social_activity_reactions(root uuid,targets uuid[])
returns table(target_id uuid,total bigint,liked boolean)
language sql stable security invoker set search_path=''
as $fn$
  select l.target_id,count(*),bool_or(l.actor_id=auth.uid())
  from public.miauboxd_social_activity_likes l
  where l.activity_id=root and l.target_id=any(targets) and cardinality(targets)<=21
  group by l.target_id;
$fn$;
revoke all on function public.miauboxd_social_activity_reactions(uuid,uuid[]) from public,anon,authenticated;
grant execute on function public.miauboxd_social_activity_reactions(uuid,uuid[]) to authenticated;

create function public.miauboxd_social_set_activity_like(root uuid,target uuid,reply uuid,wanted boolean)
returns void language plpgsql security invoker set search_path=''
as $fn$
begin
  if auth.uid() is null or wanted is null then raise exception 'Invalid actor' using errcode='42501'; end if;
  if wanted then
    insert into public.miauboxd_social_activity_likes(activity_id,target_id,reply_id) values(root,target,reply)
      on conflict(actor_id,target_id) do nothing;
  else
    delete from public.miauboxd_social_activity_likes where actor_id=auth.uid() and activity_id=root and target_id=target;
  end if;
end;
$fn$;
revoke all on function public.miauboxd_social_set_activity_like(uuid,uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.miauboxd_social_set_activity_like(uuid,uuid,uuid,boolean) to authenticated;

create function public.miauboxd_social_send_activity_reply(reply_id uuid,root uuid,recipient uuid,content text)
returns void language sql security invoker set search_path=''
as $fn$
  insert into public.miauboxd_social_activity_replies(id,activity_id,reply_to,body)
  values(reply_id,root,recipient,btrim(content)) on conflict(id) do nothing;
$fn$;
revoke all on function public.miauboxd_social_send_activity_reply(uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.miauboxd_social_send_activity_reply(uuid,uuid,uuid,text) to authenticated;

-- Replacing an event must not attach old comments to a new episode.
create function miauboxd_private.rotate_activity_id()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
  if old.happened_at is distinct from new.happened_at or old.episode is distinct from new.episode then
    if auth.uid() is distinct from new.user_id then raise exception 'Invalid actor' using errcode='42501'; end if;
    delete from public.miauboxd_social_activity_likes where activity_id=old.id;
    delete from public.miauboxd_social_activity_replies where activity_id=old.id;
    new.id:=gen_random_uuid();
  end if;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.rotate_activity_id() from public,anon,authenticated;
create trigger miauboxd_rotate_activity_id before update of happened_at,episode
on public.miauboxd_social_activity for each row execute function miauboxd_private.rotate_activity_id();
commit;
