-- Server-only token storage, separate from public metadata cache.
begin;
create table if not exists public.miau_catalog_igdb_token (
  singleton boolean primary key default true check(singleton),
  access_token text not null,
  expires_at timestamptz not null,
  generation uuid not null
);
alter table public.miau_catalog_igdb_token enable row level security;
revoke all on public.miau_catalog_igdb_token from public, anon, authenticated;
grant select, insert, update, delete on public.miau_catalog_igdb_token to service_role;
commit;
