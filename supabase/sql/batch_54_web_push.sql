begin;
create table if not exists public.miau_web_push_devices (
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  app_id text not null default 'miauboxd' check (app_id = 'miauboxd'),
  endpoint text not null check (length(endpoint) <= 2048 and endpoint ~ '^https://(fcm[.]googleapis[.]com|updates[.]push[.]services[.]mozilla[.]com|web[.]push[.]apple[.]com|[a-z0-9-]+[.]notify[.]windows[.]com)/[^[:space:]#]+),
  p256dh text not null check (p256dh ~ '^[A-Za-z0-9_-]{87}$'),
  auth_key text not null check (auth_key ~ '^[A-Za-z0-9_-]{22}$'),
  updated_at timestamptz not null default now(),
  primary key (user_id, app_id, endpoint),
  unique (app_id, endpoint)
);
alter table public.miau_web_push_devices enable row level security;
revoke all on public.miau_web_push_devices from public, anon, authenticated;
grant select, insert, update, delete on public.miau_web_push_devices to authenticated;
grant all on public.miau_web_push_devices to service_role;
create policy miau_web_push_own_select on public.miau_web_push_devices for select to authenticated using ((select auth.uid())=user_id);
create policy miau_web_push_own_insert on public.miau_web_push_devices for insert to authenticated with check ((select auth.uid())=user_id);
create policy miau_web_push_own_update on public.miau_web_push_devices for update to authenticated using ((select auth.uid())=user_id) with check ((select auth.uid())=user_id);
create policy miau_web_push_own_delete on public.miau_web_push_devices for delete to authenticated using ((select auth.uid())=user_id);
commit;
),
  p256dh text not null check (p256dh ~ '^[A-Za-z0-9_-]{87}$'),
  auth_key text not null check (auth_key ~ '^[A-Za-z0-9_-]{22}$'),
  updated_at timestamptz not null default now(),
  primary key (user_id, app_id, endpoint),
  unique (app_id, endpoint)
);
alter table public.miau_web_push_devices enable row level security;
revoke all on public.miau_web_push_devices from public, anon, authenticated;
grant select, insert, update, delete on public.miau_web_push_devices to authenticated;
grant all on public.miau_web_push_devices to service_role;
create policy miau_web_push_own_select on public.miau_web_push_devices for select to authenticated using ((select auth.uid())=user_id);
create policy miau_web_push_own_insert on public.miau_web_push_devices for insert to authenticated with check ((select auth.uid())=user_id);
create policy miau_web_push_own_update on public.miau_web_push_devices for update to authenticated using ((select auth.uid())=user_id) with check ((select auth.uid())=user_id);
create policy miau_web_push_own_delete on public.miau_web_push_devices for delete to authenticated using ((select auth.uid())=user_id);
commit;
