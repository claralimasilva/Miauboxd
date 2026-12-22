-- Disposable PostgreSQL only: minimal schema of the already-present prerequisites.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;
create schema auth;
create schema miauboxd_private;
create function auth.uid() returns uuid language sql stable as
$$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
create function auth.jwt() returns jsonb language sql stable as
$$ select coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb,'{}'::jsonb) $$;
create table public.miauboxd_social_profiles (
  user_id uuid primary key,display_name text not null,moderated boolean not null default false
);
create table public.miauboxd_friendships (
  member_low uuid not null,member_high uuid not null,
  request_id uuid not null default gen_random_uuid(),accepted_at timestamptz,
  primary key(member_low,member_high)
);
create table public.miauboxd_social_blocks (
  blocker_id uuid not null,blocked_id uuid not null,primary key(blocker_id,blocked_id)
);
insert into public.miauboxd_social_profiles(user_id,display_name) values
 ('00000000-0000-0000-0000-000000000001','A'),
 ('00000000-0000-0000-0000-000000000002','B'),
 ('00000000-0000-0000-0000-000000000003','C'),
 ('00000000-0000-0000-0000-000000000004','D');
insert into public.miauboxd_friendships(member_low,member_high,accepted_at) values
 ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',now()),
 ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003',now()),
 ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000004',null);
