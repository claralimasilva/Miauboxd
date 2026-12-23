-- Batch 71 candidate: server-side admin moderation for award community suggestions.
-- NOT DEPLOYED automatically. Apply AFTER docs/batch-60/award-books-candidate.sql,
-- only after CI validation and explicit operator authorization.
-- Preserves any already-published/open ballot and existing votes.
begin;

create table if not exists miauboxd_award_private.admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  granted_at timestamptz not null default clock_timestamp(),
  note text not null default '' check (length(note) <= 200)
);
alter table miauboxd_award_private.admins enable row level security;
revoke all on table miauboxd_award_private.admins from public, anon, authenticated;
grant usage on schema miauboxd_award_private to service_role;
grant select, insert, delete on table miauboxd_award_private.admins to service_role;

create or replace function miauboxd_award_private.is_admin() returns boolean
language sql stable security definer set search_path = '' as $fn$
  select auth.uid() is not null
    and not coalesce((auth.jwt()->>'is_anonymous')::boolean, false)
    and coalesce(miau_oauth_private.app_allowed('miauboxd'), false)
    and exists (
      select 1 from miauboxd_award_private.admins a
      where a.user_id = auth.uid()
    )
$fn$;
revoke all on function miauboxd_award_private.is_admin() from public, anon, authenticated, service_role;

create or replace function miauboxd_award_private.catalog_id_valid(p_kind text, p_catalog_id text)
returns boolean language sql immutable set search_path = '' as $fn$
  select case p_kind
    when 'film' then p_catalog_id ~ '^(tmdb:movie:[1-9][0-9]{0,11}|imdb:tt[0-9]+)$'
    when 'series' then p_catalog_id ~ '^(tmdb:tv:[1-9][0-9]{0,11}|tvmaze:[1-9][0-9]{0,11}|imdb:tt[0-9]+)$'
    when 'anime' then p_catalog_id ~ '^(mal|anilist):[1-9][0-9]{0,11}$'
    when 'game' then p_catalog_id ~ '^(rawg|steam|igdb):[1-9][0-9]{0,11}$'
    when 'book' then p_catalog_id ~ '^(isbn:(978|979)[0-9]{10}|openlibrary:/works/OL[0-9]{1,12}W|google:[A-Za-z0-9_-]{1,40}|applebooks:[1-9][0-9]{0,11})$'
    else false
  end
$fn$;
revoke all on function miauboxd_award_private.catalog_id_valid(text, text) from public, anon, authenticated, service_role;

create or replace function miauboxd_award_private.default_evidence_url(p_catalog_id text)
returns text language sql immutable set search_path = '' as $fn$
  select case
    when p_catalog_id like 'tmdb:movie:%' then 'https://www.themoviedb.org/movie/' || split_part(p_catalog_id, ':', 3)
    when p_catalog_id like 'tmdb:tv:%' then 'https://www.themoviedb.org/tv/' || split_part(p_catalog_id, ':', 3)
    when p_catalog_id like 'imdb:%' then 'https://www.imdb.com/title/' || split_part(p_catalog_id, ':', 2) || '/'
    when p_catalog_id like 'tvmaze:%' then 'https://www.tvmaze.com/shows/' || split_part(p_catalog_id, ':', 2)
    when p_catalog_id like 'mal:%' then 'https://myanimelist.net/anime/' || split_part(p_catalog_id, ':', 2)
    when p_catalog_id like 'anilist:%' then 'https://anilist.co/anime/' || split_part(p_catalog_id, ':', 2)
    when p_catalog_id like 'rawg:%' then 'https://rawg.io/games/' || split_part(p_catalog_id, ':', 2)
    when p_catalog_id like 'steam:%' then 'https://store.steampowered.com/app/' || split_part(p_catalog_id, ':', 2) || '/'
    when p_catalog_id like 'igdb:%' then 'https://www.igdb.com/games'
    when p_catalog_id like 'isbn:%' then 'https://openlibrary.org/isbn/' || split_part(p_catalog_id, ':', 2)
    when p_catalog_id like 'openlibrary:%' then 'https://openlibrary.org' || substr(p_catalog_id, 13)
    when p_catalog_id like 'google:%' then 'https://books.google.com/books?id=' || split_part(p_catalog_id, ':', 2)
    when p_catalog_id like 'applebooks:%' then 'https://books.apple.com/book/id' || split_part(p_catalog_id, ':', 2)
    else null
  end
$fn$;
revoke all on function miauboxd_award_private.default_evidence_url(text) from public, anon, authenticated, service_role;

create or replace function public.miauboxd_award_is_admin() returns boolean
language sql stable security definer set search_path = '' as $fn$
  select miauboxd_award_private.is_admin()
$fn$;
revoke all on function public.miauboxd_award_is_admin() from public, anon, authenticated;
grant execute on function public.miauboxd_award_is_admin() to authenticated;

-- Admin-only pending suggestions queue. Aggregates counts without exposing
-- individual submitter IDs or private votes.
create or replace function public.miauboxd_award_pending_suggestions(p_year integer default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare
  e public.miauboxd_award_editions%rowtype;
  v_items jsonb;
  v_works jsonb;
begin
  if not miauboxd_award_private.is_admin() then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  if p_year is null then
    select * into e from public.miauboxd_award_editions order by year desc limit 1;
  else
    select * into e from public.miauboxd_award_editions where year = p_year;
  end if;
  if not found then
    return 'null'::jsonb;
  end if;

  with grouped as (
    select
      s.year,
      s.category_key,
      c.kind,
      s.catalog_id,
      (array_agg(s.suggested_title order by s.created_at desc, s.suggested_title))[1] as title,
      count(*)::integer as suggestion_count,
      min(s.created_at) as first_suggested_at,
      max(s.created_at) as last_suggested_at
    from public.miauboxd_award_suggestions s
    join public.miauboxd_award_categories c on c.key = s.category_key
    where s.year = e.year and s.moderation = 'pending'
    group by s.year, s.category_key, c.kind, s.catalog_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'year', g.year,
    'category', g.category_key,
    'kind', g.kind,
    'catalog_id', g.catalog_id,
    'title', g.title,
    'suggestion_count', g.suggestion_count,
    'first_suggested_at', g.first_suggested_at,
    'last_suggested_at', g.last_suggested_at,
    'matched_work_id', w.id,
    'matched_title', w.title,
    'matched_poster', w.poster_url,
    'matched_release_year', case when w.id is null then null else extract(year from w.release_date)::integer end,
    'already_in_category', w.id is not null and exists(
      select 1 from public.miauboxd_award_nominees n
      where n.year = g.year and n.category_key = g.category_key
        and n.work_id = w.id and n.moderation = 'approved'
    ),
    'existing_aliases', coalesce((
      select jsonb_agg(a2.catalog_id order by a2.catalog_id)
      from public.miauboxd_award_work_aliases a2
      where w.id is not null and a2.work_id = w.id and a2.year = g.year and a2.kind = g.kind
    ), '[]'::jsonb)
  ) order by g.first_suggested_at asc, g.category_key asc, g.title asc), '[]'::jsonb)
  into v_items
  from grouped g
  left join public.miauboxd_award_work_aliases a
    on a.year = g.year and a.kind = g.kind and a.catalog_id = g.catalog_id
  left join public.miauboxd_award_works w
    on w.id = a.work_id and w.year = g.year and w.kind = g.kind;

  select coalesce(jsonb_agg(jsonb_build_object(
    'work_id', w.id,
    'kind', w.kind,
    'title', w.title,
    'release_year', extract(year from w.release_date)::integer,
    'poster', w.poster_url,
    'catalog_ids', coalesce((
      select jsonb_agg(a.catalog_id order by a.catalog_id)
      from public.miauboxd_award_work_aliases a
      where a.work_id = w.id and a.year = w.year and a.kind = w.kind
    ), '[]'::jsonb)
  ) order by w.kind asc, w.title asc, w.id asc), '[]'::jsonb)
  into v_works
  from public.miauboxd_award_works w
  where w.year = e.year;

  return jsonb_build_object(
    'year', e.year,
    'published', e.published,
    'can_moderate', not e.published and clock_timestamp() < e.opens_at,
    'items', v_items,
    'existing_works', v_works
  );
end $fn$;
revoke all on function public.miauboxd_award_pending_suggestions(integer) from public, anon, authenticated;
grant execute on function public.miauboxd_award_pending_suggestions(integer) to authenticated;

-- Admin-only moderation action with phase lock, work/alias deduplication, and
-- preservation of already-published/open ballots.
create or replace function public.miauboxd_award_moderate_suggestion(
  p_year integer,
  p_category text,
  p_catalog_id text,
  p_decision text,
  p_title text default null,
  p_release_year integer default null,
  p_poster_url text default null,
  p_evidence_url text default null,
  p_work_id uuid default null
) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare
  e public.miauboxd_award_editions%rowtype;
  v_kind text;
  v_pending_title text;
  v_alias_work_id uuid;
  v_target_work_id uuid;
  v_existing boolean := false;
  v_title text;
  v_release_year integer;
  v_release_date date;
  v_poster text;
  v_evidence text;
  v_nominee_mod text;
  v_approved_count integer;
  v_updated integer;
begin
  if not miauboxd_award_private.is_admin() then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  if p_decision not in ('approved', 'rejected') then
    raise exception 'Invalid moderation decision' using errcode = '22023';
  end if;

  select * into e from public.miauboxd_award_editions where year = p_year for update;
  if not found then
    raise exception 'Edition not found' using errcode = '22023';
  end if;
  if e.published or clock_timestamp() >= e.opens_at then
    raise exception 'Edition frozen or voting already open' using errcode = '22023';
  end if;

  select kind into v_kind from public.miauboxd_award_categories where key = p_category;
  if not found or not miauboxd_award_private.catalog_id_valid(v_kind, p_catalog_id) then
    raise exception 'Invalid category or catalog identity' using errcode = '22023';
  end if;

  select s.suggested_title into v_pending_title
  from public.miauboxd_award_suggestions s
  where s.year = p_year
    and s.category_key = p_category
    and s.catalog_id = p_catalog_id
    and s.moderation = 'pending'
  order by s.created_at desc, s.suggested_title asc
  limit 1
  for update;
  if not found then
    raise exception 'Pending suggestion not found' using errcode = '22023';
  end if;

  if p_decision = 'rejected' then
    update public.miauboxd_award_suggestions s
      set moderation = 'rejected'
    where s.year = p_year
      and s.category_key = p_category
      and s.catalog_id = p_catalog_id
      and s.moderation = 'pending';
    get diagnostics v_updated = row_count;
    return jsonb_build_object(
      'decision', 'rejected',
      'work_id', null,
      'updated_suggestions', v_updated,
      'deduplicated', false
    );
  end if;

  v_poster := nullif(trim(coalesce(p_poster_url, '')), '');
  if v_poster is not null and (length(v_poster) > 2048 or v_poster not like 'https://%') then
    raise exception 'Invalid poster URL' using errcode = '22023';
  end if;

  select a.work_id into v_alias_work_id
  from public.miauboxd_award_work_aliases a
  where a.year = p_year and a.kind = v_kind and a.catalog_id = p_catalog_id;

  if v_alias_work_id is not null and p_work_id is not null and v_alias_work_id <> p_work_id then
    raise exception 'Catalog alias already belongs to another work' using errcode = '22023';
  end if;

  v_target_work_id := coalesce(v_alias_work_id, p_work_id);

  if v_target_work_id is not null then
    v_existing := true;
    perform 1 from public.miauboxd_award_works w
    where w.id = v_target_work_id and w.year = p_year and w.kind = v_kind
    for update;
    if not found then
      raise exception 'Target work not found for edition and kind' using errcode = '22023';
    end if;

    if v_poster is not null then
      update public.miauboxd_award_works
        set poster_url = v_poster
      where id = v_target_work_id and poster_url is null;
    end if;

    insert into public.miauboxd_award_work_aliases(work_id, year, kind, catalog_id)
    values (v_target_work_id, p_year, v_kind, p_catalog_id)
    on conflict (year, kind, catalog_id) do nothing;
  else
    v_title := nullif(trim(coalesce(p_title, v_pending_title)), '');
    if v_title is null or length(v_title) > 300 then
      raise exception 'Invalid work title' using errcode = '22023';
    end if;

    v_release_year := coalesce(p_release_year, p_year);
    if v_release_year < 1800 or v_release_year > p_year then
      raise exception 'Invalid release year' using errcode = '22023';
    end if;
    v_release_date := least(
      make_date(v_release_year, 1, 1),
      (e.opens_at at time zone 'America/Sao_Paulo')::date
    );

    v_evidence := coalesce(
      nullif(trim(coalesce(p_evidence_url, '')), ''),
      miauboxd_award_private.default_evidence_url(p_catalog_id)
    );
    if v_evidence is null or length(v_evidence) > 2048 or v_evidence not like 'https://%' then
      raise exception 'Invalid evidence URL' using errcode = '22023';
    end if;

    insert into public.miauboxd_award_works(year, kind, title, release_date, poster_url, evidence_url)
    values (p_year, v_kind, v_title, v_release_date, v_poster, v_evidence)
    returning id into v_target_work_id;

    insert into public.miauboxd_award_work_aliases(work_id, year, kind, catalog_id)
    values (v_target_work_id, p_year, v_kind, p_catalog_id);
  end if;

  select n.moderation into v_nominee_mod
  from public.miauboxd_award_nominees n
  where n.year = p_year and n.category_key = p_category and n.work_id = v_target_work_id;

  if not found then
    select count(*) into v_approved_count
    from public.miauboxd_award_nominees n
    where n.year = p_year and n.category_key = p_category and n.moderation = 'approved';
    if v_approved_count >= 200 then
      raise exception 'Too many nominees' using errcode = '22023';
    end if;
    insert into public.miauboxd_award_nominees(year, category_key, kind, work_id, moderation, origin)
    values (p_year, p_category, v_kind, v_target_work_id, 'approved', 'community');
  elsif v_nominee_mod <> 'approved' then
    select count(*) into v_approved_count
    from public.miauboxd_award_nominees n
    where n.year = p_year and n.category_key = p_category and n.moderation = 'approved';
    if v_approved_count >= 200 then
      raise exception 'Too many nominees' using errcode = '22023';
    end if;
    update public.miauboxd_award_nominees
      set moderation = 'approved'
    where year = p_year and category_key = p_category and work_id = v_target_work_id;
  end if;

  update public.miauboxd_award_suggestions s
    set moderation = 'approved'
  where s.year = p_year
    and s.category_key = p_category
    and s.moderation = 'pending'
    and (
      s.catalog_id = p_catalog_id
      or exists (
        select 1 from public.miauboxd_award_work_aliases a
        where a.work_id = v_target_work_id
          and a.year = p_year
          and a.kind = v_kind
          and a.catalog_id = s.catalog_id
      )
    );
  get diagnostics v_updated = row_count;

  return jsonb_build_object(
    'decision', 'approved',
    'work_id', v_target_work_id,
    'updated_suggestions', v_updated,
    'deduplicated', v_existing
  );
end $fn$;
revoke all on function public.miauboxd_award_moderate_suggestion(integer, text, text, text, text, integer, text, text, uuid) from public, anon, authenticated;
grant execute on function public.miauboxd_award_moderate_suggestion(integer, text, text, text, text, integer, text, text, uuid) to authenticated;

-- Idempotently allow only POST on the three moderation RPCs for the Miauboxd OAuth app.
do $oauth$
declare
  body text;
  anchor constant text := '  if not miau_oauth_private.app_allowed(''miauboxd'') or';
  marker constant text := '-- MIAUBOXD_AWARD_MODERATION_OAUTH_SCOPE_V1';
  routes constant text := $routes$
  -- MIAUBOXD_AWARD_MODERATION_OAUTH_SCOPE_V1
  if current_setting('request.method', true) = 'POST'
    and route in (
      '/rpc/miauboxd_award_is_admin',
      '/rpc/miauboxd_award_pending_suggestions',
      '/rpc/miauboxd_award_moderate_suggestion'
    )
    and miau_oauth_private.app_allowed('miauboxd') then
    return;
  end if;
$routes$;
begin
  select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) into body;
  if position(routes in body) > 0 then
    return;
  end if;
  if body is null
    or position(marker in body) > 0
    or position('/rpc/miauboxd_award_is_admin' in body) > 0
    or position('/rpc/miauboxd_award_pending_suggestions' in body) > 0
    or position('/rpc/miauboxd_award_moderate_suggestion' in body) > 0
    or length(body) - length(replace(body, anchor, '')) <> length(anchor) then
    raise exception 'Unexpected OAuth pre-request hook; abort';
  end if;
  execute replace(body, anchor, routes || anchor);
end $oauth$;

notify pgrst, 'reload schema';
commit;
