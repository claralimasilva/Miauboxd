-- Batch 57.2 candidate schema, NOT DEPLOYED.
-- Run in an isolated test database before promotion. No seeds or active edition.
begin;
create table public.miauboxd_award_editions (
  year integer primary key check (year between 2026 and 2200),
  rules text not null check (length(rules) between 1 and 20000),
  opens_at timestamptz not null,
  closes_at timestamptz not null,
  published boolean not null default false,
  check (opens_at < closes_at)
);
create table public.miauboxd_award_categories (
  key text primary key,
  kind text not null check (kind in ('film','series','anime','game')),
  prize text not null check (prize in ('gold','hairball')),
  unique (key, kind),
  unique (kind, prize),
  check (key = (case prize when 'gold' then 'best_' else 'worst_' end) || kind)
);
insert into public.miauboxd_award_categories (key, kind, prize)
select prefix || kind, kind, prize
from (values ('best_', 'gold'), ('worst_', 'hairball')) p(prefix, prize)
cross join (values ('film'), ('series'), ('anime'), ('game')) k(kind);
create table public.miauboxd_award_works (
  id uuid primary key default gen_random_uuid(),
  year integer not null references public.miauboxd_award_editions(year),
  kind text not null check (kind in ('film','series','anime','game')),
  title text not null check (length(trim(title)) between 1 and 300),
  release_date date not null,
  poster_url text check (poster_url is null or (length(poster_url) <= 2048 and poster_url like 'https://%')),
  evidence_url text not null check (length(evidence_url) <= 2048 and evidence_url like 'https://%'),
  unique (id, year, kind),
  check (extract(year from release_date)::integer = year)
);
create table public.miauboxd_award_work_aliases (
  work_id uuid not null,
  year integer not null,
  kind text not null,
  catalog_id text not null check (catalog_id ~ '^(imdb:tt[0-9]+|(tmdb:movie|tmdb:tv|tvmaze|mal|anilist|rawg|steam|igdb|trakt:movie|trakt:show):[1-9][0-9]{0,11})$'),
  primary key (year, kind, catalog_id),
  foreign key (work_id, year, kind) references public.miauboxd_award_works(id, year, kind) on delete cascade
);
create table public.miauboxd_award_nominees (
  year integer not null,
  category_key text not null,
  kind text not null,
  work_id uuid not null,
  moderation text not null default 'pending' check (moderation in ('pending','approved','rejected')),
  primary key (year, category_key, work_id),
  foreign key (work_id, year, kind) references public.miauboxd_award_works(id, year, kind),
  foreign key (category_key, kind) references public.miauboxd_award_categories(key, kind)
);
-- Until the voting/publication RPC is reviewed, these are admin-only.
-- No visitor can inspect draft nominees or modify categories.
alter table public.miauboxd_award_editions enable row level security;
alter table public.miauboxd_award_categories enable row level security;
alter table public.miauboxd_award_works enable row level security;
alter table public.miauboxd_award_work_aliases enable row level security;
alter table public.miauboxd_award_nominees enable row level security;
revoke all on public.miauboxd_award_editions, public.miauboxd_award_categories,
 public.miauboxd_award_works, public.miauboxd_award_work_aliases,
 public.miauboxd_award_nominees from public, anon, authenticated, service_role;
grant select, insert, update, delete on public.miauboxd_award_editions,
 public.miauboxd_award_works, public.miauboxd_award_work_aliases,
 public.miauboxd_award_nominees to service_role;
grant select on public.miauboxd_award_categories to service_role;
commit;
