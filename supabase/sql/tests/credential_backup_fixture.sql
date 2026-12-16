-- CI only; hosted database already has shared backups.
create table public.miau_backups(user_id uuid references auth.users(id) on delete cascade,app_id text not null,payload jsonb not null default '{}',primary key(user_id,app_id));
