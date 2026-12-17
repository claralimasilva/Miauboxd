-- OpenCritic's shared subscription: count all attempted upstream calls.
-- Rolling windows deliberately do not rely on provider's midnight or billing day.
begin;
create table if not exists public.miau_opencritic_usage (
  id bigint generated always as identity primary key,
  attempted_at timestamptz not null default clock_timestamp(),
  is_search boolean not null
);
alter table public.miau_opencritic_usage enable row level security;
revoke all on public.miau_opencritic_usage from public, anon, authenticated;
grant select,insert,delete on public.miau_opencritic_usage to service_role;
grant usage,select on sequence public.miau_opencritic_usage_id_seq to service_role;

create or replace function public.miau_opencritic_reserve(p_search boolean)
returns boolean language plpgsql security invoker set search_path='' as $$
declare
  t timestamptz;
  day_count bigint;
  search_count bigint;
  month_count bigint;
  recent_count bigint;
begin
  if p_search is null then return false; end if;
  perform pg_catalog.pg_advisory_xact_lock(583504, 1);
  t := pg_catalog.clock_timestamp();
  delete from public.miau_opencritic_usage where attempted_at <= t - interval '31 days';
  select count(*),
    count(*) filter (where attempted_at > t - interval '24 hours'),
    count(*) filter (where attempted_at > t - interval '24 hours' and is_search),
    count(*) filter (where attempted_at > t - interval '1 second')
  into month_count, day_count, search_count, recent_count
  from public.miau_opencritic_usage;
  -- Reserve 2 MB per attempt: 4096 * 2 MB = 8192 MB in any 31 days.
  if month_count >= 4096 or day_count >= 180
     or (p_search and search_count >= 20) or recent_count >= 2 then
    return false;
  end if;
  insert into public.miau_opencritic_usage(attempted_at,is_search) values(t,p_search);
  return true;
end;
$$;
revoke all on function public.miau_opencritic_reserve(boolean) from public,anon,authenticated;
grant execute on function public.miau_opencritic_reserve(boolean) to service_role;
commit;
