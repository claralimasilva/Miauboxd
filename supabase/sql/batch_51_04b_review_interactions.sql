-- 51.4b: review reactions and compact flat reply threads.
begin;
alter table public.miauboxd_social_reviews add column id uuid not null default gen_random_uuid() unique;

create table public.miauboxd_social_replies (
  id uuid primary key,
  review_id uuid not null references public.miauboxd_social_reviews(id) on delete cascade,
  author_id uuid not null default auth.uid() references public.miauboxd_social_profiles(user_id) on delete cascade,
  reply_to uuid references public.miauboxd_social_profiles(user_id) on delete set null,
  body text not null check(char_length(btrim(body)) between 1 and 1000),
  created_at timestamptz not null default now(),
  unique(review_id,id)
);
create index miauboxd_replies_page on public.miauboxd_social_replies(review_id,id);
create index miauboxd_replies_author on public.miauboxd_social_replies(author_id,created_at);
alter table public.miauboxd_social_replies enable row level security;
revoke all on public.miauboxd_social_replies from public,anon,authenticated;
grant select,delete on public.miauboxd_social_replies to authenticated;
grant insert(id,review_id,reply_to,body),update(body) on public.miauboxd_social_replies to authenticated;
create policy miauboxd_replies_read on public.miauboxd_social_replies for select to authenticated
using (
  exists(select 1 from public.miauboxd_social_reviews r where r.id=review_id)
  and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=author_id)
  and (reply_to is null or exists(select 1 from public.miauboxd_social_profiles p where p.user_id=reply_to))
);
create policy miauboxd_replies_insert on public.miauboxd_social_replies for insert to authenticated
with check(author_id=auth.uid()
  and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=author_id)
  and exists(select 1 from public.miauboxd_social_reviews r where r.id=review_id)
  and (reply_to is null or exists(select 1 from public.miauboxd_social_profiles p where p.user_id=reply_to)));
create policy miauboxd_replies_update on public.miauboxd_social_replies for update to authenticated
using(author_id=auth.uid()) with check(author_id=auth.uid()
  and exists(select 1 from public.miauboxd_social_reviews r where r.id=review_id));
create policy miauboxd_replies_delete on public.miauboxd_social_replies for delete to authenticated using(author_id=auth.uid());

-- A reply target must be the review author or a currently visible participant.
-- Serialize by actor for modest anti-spam limits. No privileged public RPC.
create function miauboxd_private.guard_review_reply()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
  if auth.uid() is distinct from new.author_id then raise exception 'Invalid actor' using errcode='42501'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.author_id::text,514));
  if exists(select 1 from public.miauboxd_social_replies x where x.id=new.id and x.author_id=new.author_id
      and x.review_id=new.review_id and x.reply_to is not distinct from new.reply_to and x.body=new.body) then
    return new;
  end if;
  if new.reply_to is not null and not exists(
    select 1 from public.miauboxd_social_reviews r where r.id=new.review_id and r.user_id=new.reply_to
    union all
    select 1 from public.miauboxd_social_replies x where x.review_id=new.review_id and x.author_id=new.reply_to
  ) then raise exception 'Reply target unavailable' using errcode='42501'; end if;
  if (select count(*) from public.miauboxd_social_replies x
      where x.author_id=new.author_id and x.created_at>now()-interval '1 hour')>=30 then
    raise exception 'Reply limit reached' using errcode='22023'; end if;
  if (select count(*) from public.miauboxd_social_replies x where x.author_id=new.author_id)>=1000 then
    raise exception 'Reply storage limit reached' using errcode='22023'; end if;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.guard_review_reply() from public,anon,authenticated;
create trigger miauboxd_guard_reply before insert on public.miauboxd_social_replies
for each row execute function miauboxd_private.guard_review_reply();

create table public.miauboxd_social_review_likes (
  actor_id uuid not null default auth.uid() references public.miauboxd_social_profiles(user_id) on delete cascade,
  review_id uuid not null references public.miauboxd_social_reviews(id) on delete cascade,
  target_id uuid not null,
  reply_id uuid,
  primary key(actor_id,target_id),
  foreign key(review_id,reply_id) references public.miauboxd_social_replies(review_id,id) on delete cascade,
  check(target_id=coalesce(reply_id,review_id))
);
create index miauboxd_review_likes_target on public.miauboxd_social_review_likes(review_id,target_id);
alter table public.miauboxd_social_review_likes enable row level security;
revoke all on public.miauboxd_social_review_likes from public,anon,authenticated;
grant select,delete on public.miauboxd_social_review_likes to authenticated;
grant insert(review_id,target_id,reply_id) on public.miauboxd_social_review_likes to authenticated;
create policy miauboxd_review_likes_read on public.miauboxd_social_review_likes for select to authenticated
using (exists(select 1 from public.miauboxd_social_reviews r where r.id=review_id)
  and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=actor_id)
  and (reply_id is null or exists(select 1 from public.miauboxd_social_replies x where x.id=reply_id)));
create policy miauboxd_review_likes_insert on public.miauboxd_social_review_likes for insert to authenticated
with check(actor_id=auth.uid()
  and exists(select 1 from public.miauboxd_social_reviews r where r.id=review_id)
  and (reply_id is null or exists(select 1 from public.miauboxd_social_replies x where x.id=reply_id)));
create policy miauboxd_review_likes_delete on public.miauboxd_social_review_likes for delete to authenticated using(actor_id=auth.uid());

create function public.miauboxd_social_review_reactions(root uuid,targets uuid[])
returns table(target_id uuid,total bigint,liked boolean)
language sql stable security invoker set search_path=''
as $fn$
  select l.target_id,count(*),bool_or(l.actor_id=auth.uid())
  from public.miauboxd_social_review_likes l
  where l.review_id=root and l.target_id=any(targets) and cardinality(targets)<=21
  group by l.target_id;
$fn$;
revoke all on function public.miauboxd_social_review_reactions(uuid,uuid[]) from public,anon,authenticated;
grant execute on function public.miauboxd_social_review_reactions(uuid,uuid[]) to authenticated;

create function public.miauboxd_social_set_review_like(root uuid,target uuid,reply uuid,wanted boolean)
returns void language plpgsql security invoker set search_path=''
as $fn$
begin
  if auth.uid() is null or wanted is null then raise exception 'Invalid actor' using errcode='42501'; end if;
  if wanted then
    insert into public.miauboxd_social_review_likes(review_id,target_id,reply_id) values(root,target,reply)
      on conflict(actor_id,target_id) do nothing;
  else
    delete from public.miauboxd_social_review_likes where actor_id=auth.uid() and review_id=root and target_id=target;
  end if;
end;
$fn$;
revoke all on function public.miauboxd_social_set_review_like(uuid,uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.miauboxd_social_set_review_like(uuid,uuid,uuid,boolean) to authenticated;

create function public.miauboxd_social_send_review_reply(reply_id uuid,root uuid,recipient uuid,content text)
returns void language sql security invoker set search_path=''
as $fn$
  insert into public.miauboxd_social_replies(id,review_id,reply_to,body)
  values(reply_id,root,recipient,btrim(content)) on conflict(id) do nothing;
$fn$;
revoke all on function public.miauboxd_social_send_review_reply(uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.miauboxd_social_send_review_reply(uuid,uuid,uuid,text) to authenticated;
commit;
