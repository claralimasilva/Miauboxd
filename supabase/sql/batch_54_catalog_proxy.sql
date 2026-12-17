-- Review and apply in staging before deploying miau-catalog.
-- No application user may read, write or consume these internal resources.
begin;
create table if not exists public.miau_catalog_cache (
  cache_key text primary key check (length(cache_key) = 64),
  payload jsonb not null,
  expires_at timestamptz not null
);
create index if not exists miau_catalog_cache_expiry on public.miau_catalog_cache(expires_at);
create table if not exists public.miau_catalog_quota (
  scope text not null check (length(scope) <= 100),
  day date not null,
  used integer not null check (used > 0),
  primary key (scope, day)
);
alter table public.miau_catalog_cache enable row level security;
alter table public.miau_catalog_quota enable row level security;
revoke all on public.miau_catalog_cache, public.miau_catalog_quota from public, anon, authenticated;
grant select, insert, update, delete on public.miau_catalog_cache, public.miau_catalog_quota to service_role;

-- One atomic reservation, shared by all isolates. No privileged definer.
create or replace function public.miau_catalog_reserve(p_scope text, p_limit integer)
returns boolean
language plpgsql security invoker set search_path = ''
as $$
declare reserved integer;
begin
  if p_limit < 1 or p_limit > 10000 or length(p_scope) > 100 then
    return false;
  end if;
  insert into public.miau_catalog_quota(scope, day, used)
  values (p_scope, (now() at time zone 'UTC')::date, 1)
  on conflict (scope, day) do update set used = public.miau_catalog_quota.used + 1
  where public.miau_catalog_quota.used < p_limit
  returning used into reserved;
  return reserved is not null;
end;
$$;
revoke all on function public.miau_catalog_reserve(text, integer) from public, anon, authenticated;
grant execute on function public.miau_catalog_reserve(text, integer) to service_role;
commit;

-- Schedule maintenance before production: remove expired cache and counters
-- older than two days, monitor storage and provider quota. Never persist API keys.
