-- Batch 57.3 candidate. Apply AFTER award-candidate-schema.sql, ONLY in isolated validation.
begin;
create schema if not exists miauboxd_award_private;
revoke all on schema miauboxd_award_private from public, anon, authenticated;

-- Freeze the approved slate and rules before opening. Row locks serialize
-- publication, candidate modifications, votes and tally.
create function miauboxd_award_private.guard_slate() returns trigger
language plpgsql security definer set search_path = '' as $$
declare y integer; frozen boolean;
begin
  if tg_op = 'UPDATE' and new.year <> old.year then
    raise exception 'Edition cannot change';
  end if;
  if tg_op = 'DELETE' then y := old.year; else y := new.year; end if;
  select published into frozen from public.miauboxd_award_editions
    where year = y for update;
  if not found or frozen then raise exception 'Edition frozen or missing'; end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;
revoke all on function miauboxd_award_private.guard_slate() from public, anon, authenticated;
create trigger award_freeze_works before insert or update or delete on public.miauboxd_award_works
for each row execute function miauboxd_award_private.guard_slate();
create trigger award_freeze_aliases before insert or update or delete on public.miauboxd_award_work_aliases
for each row execute function miauboxd_award_private.guard_slate();
create trigger award_freeze_nominees before insert or update or delete on public.miauboxd_award_nominees
for each row execute function miauboxd_award_private.guard_slate();

create function miauboxd_award_private.guard_edition() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    if old.published then raise exception 'Edition frozen'; end if;
    return old;
  end if;
  if tg_op = 'INSERT' then
    if new.published then raise exception 'Create a draft first'; end if;
    return new;
  end if;
  if old.published or new.year <> old.year then raise exception 'Edition frozen'; end if;
  if new.published then
    if clock_timestamp() >= new.opens_at then raise exception 'Publish before opening'; end if;
    if not exists (select 1 from public.miauboxd_award_nominees n
      where n.year = new.year and n.moderation = 'approved') then
      raise exception 'No approved nominees';
    end if;
    if exists (select 1 from public.miauboxd_award_nominees n
      join public.miauboxd_award_works w on w.id = n.work_id
      where n.year = new.year and n.moderation = 'approved' and
        (w.release_date > (new.opens_at at time zone 'America/Sao_Paulo')::date
         or not exists (select 1 from public.miauboxd_award_work_aliases a
                         where a.work_id = w.id and a.year = n.year))) then
      raise exception 'Approved nominee lacks verified identity or has future release';
    end if;
    if exists (select 1 from public.miauboxd_award_nominees
      where year = new.year and moderation = 'approved'
      group by category_key having count(*) > 200) then
      raise exception 'Too many nominees';
    end if;
  end if;
  return new;
end $$;
revoke all on function miauboxd_award_private.guard_edition() from public, anon, authenticated;
create trigger award_freeze_edition before insert or update or delete on public.miauboxd_award_editions
for each row execute function miauboxd_award_private.guard_edition();

grant select on public.miauboxd_award_editions, public.miauboxd_award_categories,
  public.miauboxd_award_nominees to anon, authenticated;
grant select (id, year, kind, title, release_date, poster_url)
  on public.miauboxd_award_works to anon, authenticated;
create policy awards_public_editions on public.miauboxd_award_editions
for select to anon, authenticated using (published);
create policy awards_public_categories on public.miauboxd_award_categories
for select to anon, authenticated using (true);
create policy awards_public_nominees on public.miauboxd_award_nominees
for select to anon, authenticated using (moderation = 'approved' and exists
  (select 1 from public.miauboxd_award_editions e where e.year = miauboxd_award_nominees.year and e.published));
create policy awards_public_works on public.miauboxd_award_works
for select to anon, authenticated using (exists
  (select 1 from public.miauboxd_award_nominees n where n.work_id = miauboxd_award_works.id
   and n.moderation = 'approved'));

create table public.miauboxd_award_votes (
  year integer not null references public.miauboxd_award_editions(year),
  category_key text not null references public.miauboxd_award_categories(key),
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  work_id uuid,
  updated_at timestamptz not null default clock_timestamp(),
  primary key (year, category_key, user_id),
  foreign key (year, category_key, work_id) references public.miauboxd_award_nominees(year, category_key, work_id)
);
create index award_vote_user_idx on public.miauboxd_award_votes(user_id);
alter table public.miauboxd_award_votes enable row level security;
revoke all on public.miauboxd_award_votes from public, anon, authenticated, service_role;
grant select, insert (year, category_key, work_id), update (work_id)
on public.miauboxd_award_votes to authenticated;
-- Hosted project already supplies this app-scope helper. Isolated test setup must
-- use the real guard migration or its fixture, never replace production guard.
create policy award_oauth_guard on public.miauboxd_award_votes as restrictive
for all to authenticated using ((select miau_oauth_private.app_allowed('miauboxd')))
with check ((select miau_oauth_private.app_allowed('miauboxd')));
create policy award_read_own on public.miauboxd_award_votes for select to authenticated
using (user_id = (select auth.uid()) and not coalesce((auth.jwt()->>'is_anonymous')::boolean, false));
create policy award_insert_own on public.miauboxd_award_votes for insert to authenticated
with check (user_id = (select auth.uid()) and not coalesce((auth.jwt()->>'is_anonymous')::boolean, false));
create policy award_update_own on public.miauboxd_award_votes for update to authenticated
using (user_id = (select auth.uid()) and not coalesce((auth.jwt()->>'is_anonymous')::boolean, false))
with check (user_id = (select auth.uid()) and not coalesce((auth.jwt()->>'is_anonymous')::boolean, false));

create function miauboxd_award_private.guard_vote() returns trigger
language plpgsql security definer set search_path = '' as $$
declare e public.miauboxd_award_editions%rowtype; t timestamptz;
begin
  if auth.uid() is null or new.user_id <> auth.uid()
     or coalesce((auth.jwt()->>'is_anonymous')::boolean, false)
     or not coalesce(miau_oauth_private.app_allowed('miauboxd'), false) then
    raise exception 'Account not authorized' using errcode = '42501';
  end if;
  if tg_op = 'UPDATE' and (new.year, new.category_key, new.user_id)
      is distinct from (old.year, old.category_key, old.user_id) then
    raise exception 'Vote identity cannot change';
  end if;
  select * into e from public.miauboxd_award_editions where year = new.year for share;
  t := clock_timestamp();
  if not found or not e.published or t < e.opens_at or t >= e.closes_at then
    raise exception 'Voting closed' using errcode = '22023';
  end if;
  if new.work_id is not null and not exists
    (select 1 from public.miauboxd_award_nominees n
     where n.year = new.year and n.category_key = new.category_key
       and n.work_id = new.work_id and n.moderation = 'approved') then
    raise exception 'Invalid nominee' using errcode = '22023';
  end if;
  if tg_op = 'UPDATE' and old.work_id is not distinct from new.work_id then
    new.updated_at := old.updated_at;
  elsif tg_op = 'UPDATE' and t < old.updated_at + interval '2 seconds' then
    raise exception 'Vote changed too recently' using errcode = '22023';
  else
    new.updated_at := t;
  end if;
  return new;
end $$;
revoke all on function miauboxd_award_private.guard_vote() from public, anon, authenticated;
create trigger award_validate_vote before insert or update on public.miauboxd_award_votes
for each row execute function miauboxd_award_private.guard_vote();

create function public.miauboxd_award_cast_vote(p_year integer, p_category text, p_work uuid)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare receipt public.miauboxd_award_votes%rowtype;
begin
  insert into public.miauboxd_award_votes(year, category_key, work_id)
  values (p_year, p_category, p_work)
  on conflict (year, category_key, user_id) do update set work_id = excluded.work_id
  returning * into receipt;
  return jsonb_build_object('work_id', receipt.work_id, 'updated_at', receipt.updated_at);
end $$;
revoke all on function public.miauboxd_award_cast_vote(integer,text,uuid) from public, anon, authenticated;
grant execute on function public.miauboxd_award_cast_vote(integer,text,uuid) to authenticated;

-- A single public request per visit. No vote counts or individual votes here.
create function public.miauboxd_award_current()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select coalesce((select jsonb_build_object(
    'year', e.year, 'rules', e.rules, 'opens_at', e.opens_at, 'closes_at', e.closes_at,
    'is_open', statement_timestamp() >= e.opens_at and statement_timestamp() < e.closes_at,
    'nominees', coalesce((select jsonb_agg(jsonb_build_object(
       'work_id', w.id, 'category', n.category_key, 'title', w.title,
       'release_year', w.year, 'poster', w.poster_url) order by w.title, w.id)
       from public.miauboxd_award_nominees n join public.miauboxd_award_works w on w.id = n.work_id
       where n.year = e.year and n.moderation = 'approved'), '[]'::jsonb))
    from public.miauboxd_award_editions e where e.published order by e.year desc limit 1), 'null'::jsonb)
$$;
revoke all on function public.miauboxd_award_current() from public, anon, authenticated;
grant execute on function public.miauboxd_award_current() to anon, authenticated;

-- Private immutable tally snapshot; publication is a separate reviewed step.
create table public.miauboxd_award_tallies (
  year integer primary key references public.miauboxd_award_editions(year),
  calculated_at timestamptz not null default clock_timestamp(),
  results jsonb not null
);
alter table public.miauboxd_award_tallies enable row level security;
revoke all on public.miauboxd_award_tallies from public, anon, authenticated, service_role;
grant select, insert on public.miauboxd_award_tallies to service_role;
create function public.miauboxd_award_tally(p_year integer) returns jsonb
language plpgsql security invoker set search_path = '' as $$
declare e public.miauboxd_award_editions%rowtype; result jsonb;
begin
  select * into e from public.miauboxd_award_editions where year = p_year for update;
  if not found or not e.published or clock_timestamp() < e.closes_at then
    raise exception 'Edition not closed';
  end if;
  select results into result from public.miauboxd_award_tallies where year = p_year;
  if found then return result; end if;
  with counts as (
    select n.category_key, n.work_id, count(v.work_id) as votes
    from public.miauboxd_award_nominees n left join public.miauboxd_award_votes v
      on v.year = n.year and v.category_key = n.category_key and v.work_id = n.work_id
    where n.year = p_year and n.moderation = 'approved' group by n.category_key,n.work_id
  ), ranked as (
    select *, sum(votes) over (partition by category_key) as total,
      max(votes) over (partition by category_key) as highest from counts
  )
  select jsonb_agg(jsonb_build_object('category',c.key,'total',
    coalesce((select max(r.total) from ranked r where r.category_key=c.key),0),
    'nominees',coalesce((select jsonb_agg(jsonb_build_object(
      'work_id',r.work_id,'votes',r.votes,
      'percent',case when r.total > 0 then round(100.0*r.votes/r.total,2) else 0 end,
      'winner',r.votes > 0 and r.votes=r.highest) order by r.votes desc,r.work_id)
      from ranked r where r.category_key=c.key),'[]'::jsonb)) order by c.key)
  into result from public.miauboxd_award_categories c;
  insert into public.miauboxd_award_tallies(year,results) values(p_year,result);
  return result;
end $$;
revoke all on function public.miauboxd_award_tally(integer) from public, anon, authenticated;
grant execute on function public.miauboxd_award_tally(integer) to service_role;
grant select on public.miauboxd_award_votes to service_role;
commit;
