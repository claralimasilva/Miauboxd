-- Batch 75 candidate: 2026 books supplement (best_book & worst_book) and safe
-- post-publication moderation (reject/archive + link alias to already-approved
-- nominee) without ever altering existing non-book nominees or votes.
-- NOT DEPLOYED automatically. Apply AFTER docs/batch-60/award-books-candidate.sql
-- and docs/batch-71/award-moderation-candidate.sql, only after CI validation and
-- explicit authorization.
begin;

alter table public.miauboxd_award_editions
  add column if not exists books_supplement_state text not null default 'none'
    check (books_supplement_state in ('none', 'collecting', 'open'));

-- Keep published editions strictly frozen except for monotonic book-supplement
-- transitions ('none' -> 'collecting' -> 'open') without mutating any other field.
create or replace function miauboxd_award_private.guard_edition() returns trigger
language plpgsql set search_path = '' as $fn$
declare
  v_best_books integer;
  v_worst_books integer;
begin
  if tg_op = 'DELETE' then
    if old.published then raise exception 'Edition frozen'; end if;
    return old;
  end if;
  if tg_op = 'INSERT' then
    if new.published then raise exception 'Create a draft first'; end if;
    if new.books_supplement_state <> 'none' then
      raise exception 'Draft edition cannot use supplement state';
    end if;
    return new;
  end if;
  if new.year <> old.year then raise exception 'Edition frozen'; end if;
  if old.published then
    if new.published is distinct from old.published
      or new.rules is distinct from old.rules
      or new.opens_at is distinct from old.opens_at
      or new.closes_at is distinct from old.closes_at
      or new.nominees_visible is distinct from old.nominees_visible then
      raise exception 'Edition frozen';
    end if;
    if new.books_supplement_state = old.books_supplement_state then
      return new;
    end if;
    if old.books_supplement_state = 'none' and new.books_supplement_state = 'collecting' then
      if clock_timestamp() >= old.closes_at then
        raise exception 'Edition already closed';
      end if;
      if exists (
        select 1 from public.miauboxd_award_nominees n
        where n.year = old.year and n.kind = 'book' and n.moderation = 'approved'
      ) then
        raise exception 'Books already published in edition';
      end if;
      return new;
    end if;
    if old.books_supplement_state = 'collecting' and new.books_supplement_state = 'open' then
      if clock_timestamp() >= old.closes_at then
        raise exception 'Edition already closed';
      end if;
      select count(*) into v_best_books
      from public.miauboxd_award_nominees n
      where n.year = old.year and n.category_key = 'best_book' and n.moderation = 'approved';
      select count(*) into v_worst_books
      from public.miauboxd_award_nominees n
      where n.year = old.year and n.category_key = 'worst_book' and n.moderation = 'approved';
      if v_best_books < 2 or v_worst_books < 2 then
        raise exception 'Requires at least 2 approved nominees in best_book and worst_book';
      end if;
      if exists (
        select 1 from public.miauboxd_award_nominees n
        join public.miauboxd_award_works w on w.id = n.work_id
        where n.year = old.year and n.kind = 'book' and n.moderation = 'approved'
          and (
            w.release_date > (old.closes_at at time zone 'America/Sao_Paulo')::date
            or not exists (
              select 1 from public.miauboxd_award_work_aliases a
              where a.work_id = w.id and a.year = n.year and a.kind = 'book'
            )
          )
      ) then
        raise exception 'Approved book nominee lacks verified identity or has future release';
      end if;
      return new;
    end if;
    raise exception 'Edition frozen';
  end if;
  if new.books_supplement_state <> 'none' then
    raise exception 'Draft edition cannot use supplement state';
  end if;
  if new.published then
    if clock_timestamp() >= new.opens_at and (new.year <> 2026 or clock_timestamp() >= new.closes_at) then raise exception 'Publication window closed'; end if;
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
end $fn$;
revoke all on function miauboxd_award_private.guard_edition() from public, anon, authenticated;

-- Allow book-only writes strictly while books_supplement_state = 'collecting'
-- (preserving all 8 non-book categories frozen), and allow alias-only INSERTs
-- to already-approved nominees when authorized via the moderation RPC.
create or replace function miauboxd_award_private.guard_slate() returns trigger
language plpgsql security definer set search_path = '' as $fn$
declare
  y integer;
  k text;
  e public.miauboxd_award_editions%rowtype;
begin
  if tg_op = 'UPDATE' and new.year <> old.year then
    raise exception 'Edition cannot change';
  end if;
  if tg_op = 'DELETE' then
    y := old.year;
    k := old.kind;
  else
    y := new.year;
    k := new.kind;
  end if;
  select * into e from public.miauboxd_award_editions where year = y for update;
  if not found then raise exception 'Edition frozen or missing'; end if;
  if not e.published then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  -- Book supplement collection window: ONLY kind = 'book' rows may change.
  if e.books_supplement_state = 'collecting'
    and clock_timestamp() < e.closes_at
    and k = 'book'
    and (tg_op <> 'UPDATE' or old.kind = 'book') then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  -- Safe alias linking on a frozen ballot: ONLY INSERT of a new alias for a
  -- work that is already an approved nominee in this edition, initiated by the
  -- admin moderation RPC in the same transaction.
  if tg_table_name = 'miauboxd_award_work_aliases'
    and tg_op = 'INSERT'
    and current_setting('miauboxd.award_safe_alias_link', true) = 'on'
    and exists (
      select 1 from public.miauboxd_award_nominees n
      where n.year = new.year and n.kind = new.kind
        and n.work_id = new.work_id and n.moderation = 'approved'
    ) then
    return new;
  end if;

  raise exception 'Edition frozen or missing';
end $fn$;
revoke all on function miauboxd_award_private.guard_slate() from public, anon, authenticated;

-- Accept book-only community suggestions while books_supplement_state = 'collecting'.
create or replace function miauboxd_award_private.guard_suggestion() returns trigger
language plpgsql security definer set search_path = '' as $suggestion$
declare
  e public.miauboxd_award_editions%rowtype;
  k text;
  n integer;
begin
  if auth.uid() is null or new.user_id <> auth.uid()
    or coalesce((auth.jwt()->>'is_anonymous')::boolean, false)
    or not coalesce(miau_oauth_private.app_allowed('miauboxd'), false) then
    raise exception 'Account not authorized' using errcode = '42501';
  end if;
  select * into e from public.miauboxd_award_editions where year = new.year for update;
  if not found then
    raise exception 'Nominations closed' using errcode = '22023';
  end if;
  select kind into k from public.miauboxd_award_categories where key = new.category_key;
  if not found then
    raise exception 'Invalid catalog identity' using errcode = '22023';
  end if;
  if e.published then
    if not (
      e.books_supplement_state = 'collecting'
      and k = 'book'
      and clock_timestamp() < e.closes_at
    ) then
      raise exception 'Nominations closed' using errcode = '22023';
    end if;
  elsif clock_timestamp() >= e.opens_at then
    raise exception 'Nominations closed' using errcode = '22023';
  end if;
  if not miauboxd_award_private.catalog_id_valid(k, new.catalog_id) then
    raise exception 'Invalid catalog identity' using errcode = '22023';
  end if;
  if exists (
    select 1 from public.miauboxd_award_suggestions s
    where s.year = new.year and s.category_key = new.category_key
      and s.user_id = new.user_id and s.catalog_id = new.catalog_id
  ) then
    return null;
  end if;
  if exists (
    select 1 from public.miauboxd_award_work_aliases a
    join public.miauboxd_award_nominees nm
      on nm.work_id = a.work_id and nm.year = a.year
    where a.year = new.year and a.catalog_id = new.catalog_id
      and nm.category_key = new.category_key and nm.moderation = 'approved'
  ) then
    return null;
  end if;
  select count(*) into n
  from public.miauboxd_award_suggestions s
  where s.year = new.year and s.category_key = new.category_key and s.user_id = new.user_id;
  if n >= 3 then raise exception 'Nomination limit reached' using errcode = '22023'; end if;
  new.created_at := clock_timestamp();
  new.moderation := 'pending';
  return new;
end $suggestion$;
revoke all on function miauboxd_award_private.guard_suggestion() from public, anon, authenticated, service_role;

-- Block voting in book categories while books_supplement_state = 'collecting';
-- existing votes and all 8 non-book categories stay untouched.
create or replace function miauboxd_award_private.guard_vote() returns trigger
language plpgsql security definer set search_path = '' as $fn$
declare
  e public.miauboxd_award_editions%rowtype;
  t timestamptz;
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
  if new.category_key in ('best_book', 'worst_book')
    and e.books_supplement_state = 'collecting' then
    raise exception 'Book supplement voting not open' using errcode = '22023';
  end if;
  if new.work_id is not null and not exists (
    select 1 from public.miauboxd_award_nominees n
    where n.year = new.year and n.category_key = new.category_key
      and n.work_id = new.work_id and n.moderation = 'approved'
  ) then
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
end $fn$;
revoke all on function miauboxd_award_private.guard_vote() from public, anon, authenticated;

-- Gate the public nominee policy at its common source: the existing public
-- works and aliases policies both consult nominees and inherit this restriction.
-- Admin moderation remains security-definer and can inspect collecting books.
drop policy if exists awards_public_nominees on public.miauboxd_award_nominees;
create policy awards_public_nominees on public.miauboxd_award_nominees
 for select to anon, authenticated using (moderation = 'approved' and exists (
   select 1 from public.miauboxd_award_editions e
   where e.year = miauboxd_award_nominees.year
     and (e.published or e.nominees_visible)
     and (e.books_supplement_state <> 'collecting' or miauboxd_award_nominees.kind <> 'book')
 ));

-- Closing an edition without opening its book supplement must still permit
-- the original eight categories to be tallied and published. A supplement
-- left collecting is never part of the results; existing legacy books (none)
-- and supplements explicitly opened (open) retain their previous behavior.
create or replace function public.miauboxd_award_tally(p_year integer) returns jsonb
language plpgsql security invoker set search_path = '' as $tally$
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
    where n.year = p_year and n.moderation = 'approved'
      and (e.books_supplement_state <> 'collecting' or n.kind <> 'book')
    group by n.category_key,n.work_id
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
  into result from public.miauboxd_award_categories c
  where e.books_supplement_state <> 'collecting' or c.kind <> 'book';
  insert into public.miauboxd_award_tallies(year,results) values(p_year,result);
  return result;
end $tally$;
revoke all on function public.miauboxd_award_tally(integer) from public, anon, authenticated;
grant execute on function public.miauboxd_award_tally(integer) to service_role;

create or replace function miauboxd_award_private.prepare_publication() returns trigger
language plpgsql security invoker set search_path = '' as $prepare$
declare e public.miauboxd_award_editions%rowtype; tally jsonb; payload jsonb;
begin
  select * into e from public.miauboxd_award_editions where year=new.year for share;
  if not found or not e.published or clock_timestamp() < e.closes_at then
    raise exception 'Edition not closed';
  end if;
  select results into tally from public.miauboxd_award_tallies where year=new.year;
  if not found then raise exception 'Tally not available'; end if;
  select jsonb_agg(jsonb_build_object(
    'category', cat->>'category', 'total', (cat->>'total')::bigint,
    'nominees', coalesce((select jsonb_agg(jsonb_build_object(
      'work_id', w.id, 'title', w.title, 'votes', (n->>'votes')::bigint,
      'percent', (n->>'percent')::numeric, 'winner', (n->>'winner')::boolean)
      order by (n->>'votes')::bigint desc, w.title, w.id)
      from jsonb_array_elements(cat->'nominees') n
      join public.miauboxd_award_works w on w.id=(n->>'work_id')::uuid and w.year=new.year),
      '[]'::jsonb)) order by cat->>'category')
    into payload from jsonb_array_elements(tally) cat;
  select coalesce(jsonb_agg(x order by x->>'category'),'[]'::jsonb) into new.categories
    from jsonb_array_elements(payload) x where x->>'category' not in ('best_book','worst_book');
  select coalesce(jsonb_agg(x order by x->>'category'),'[]'::jsonb) into new.book_categories
    from jsonb_array_elements(payload) x where x->>'category' in ('best_book','worst_book')
    and e.books_supplement_state <> 'collecting'
    and exists(select 1 from public.miauboxd_award_nominees n
      where n.year=new.year and n.kind='book' and n.moderation='approved');
  if jsonb_array_length(new.book_categories) not in (0,2) then
    raise exception 'Incomplete book tally';
  end if;
  if new.categories is null or jsonb_array_length(new.categories) <> 8 then
    raise exception 'Incomplete tally';
  end if;
  new.published_at := clock_timestamp();
  return new;
end $prepare$;
revoke all on function miauboxd_award_private.prepare_publication() from public, anon, authenticated;

-- Public slate v3: keeps books hidden while books_supplement_state = 'collecting'
-- and exposes books_supplement_state / book_nominations_open additively.
create or replace function public.miauboxd_award_current_v3()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select coalesce((select jsonb_build_object(
    'books_enabled',
      (not e.published)
      or (
        e.books_supplement_state <> 'collecting'
        and exists (
          select 1 from public.miauboxd_award_nominees bn
          where bn.year = e.year and bn.kind = 'book' and bn.moderation = 'approved'
        )
      ),
    'books_supplement_state', e.books_supplement_state,
    'book_nominations_open',
      e.published
      and e.books_supplement_state = 'collecting'
      and statement_timestamp() < e.closes_at,
    'year', e.year,
    'rules', e.rules,
    'opens_at', e.opens_at,
    'closes_at', e.closes_at,
    'is_open', e.published and statement_timestamp() >= e.opens_at and statement_timestamp() < e.closes_at,
    'nominations_open', not e.published and statement_timestamp() < e.opens_at,
    'has_results', exists (select 1 from public.miauboxd_award_publications p where p.year = e.year),
    'nominees', coalesce((select jsonb_agg(jsonb_build_object(
      'work_id', w.id,
      'category', n.category_key,
      'title', w.title,
      'origin', n.origin,
      'release_year', extract(year from w.release_date)::integer,
      'poster', w.poster_url,
      'catalog_ids', coalesce((
        select jsonb_agg(a.catalog_id order by a.catalog_id)
        from public.miauboxd_award_work_aliases a
        where a.work_id = w.id and a.year = w.year and a.kind = w.kind
      ), '[]'::jsonb)
    ) order by w.title, w.id)
    from public.miauboxd_award_nominees n
    join public.miauboxd_award_works w on w.id = n.work_id
    where n.year = e.year
      and n.moderation = 'approved'
      and (not (e.published and e.books_supplement_state = 'collecting') or n.kind <> 'book')
    ), '[]'::jsonb)
  )
  from public.miauboxd_award_editions e
  where e.published or e.nominees_visible
  order by e.year desc limit 1), 'null'::jsonb)
$$;
revoke all on function public.miauboxd_award_current_v3() from public, anon, authenticated;
grant execute on function public.miauboxd_award_current_v3() to anon, authenticated;

-- Admin-only pending queue with supplement counters and approved categories per work.
create or replace function public.miauboxd_award_pending_suggestions(p_year integer default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare
  e public.miauboxd_award_editions%rowtype;
  v_items jsonb;
  v_works jsonb;
  v_best_books integer;
  v_worst_books integer;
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

  select count(*) into v_best_books
  from public.miauboxd_award_nominees n
  where n.year = e.year and n.category_key = 'best_book' and n.moderation = 'approved';

  select count(*) into v_worst_books
  from public.miauboxd_award_nominees n
  where n.year = e.year and n.category_key = 'worst_book' and n.moderation = 'approved';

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
    ), '[]'::jsonb),
    'approved_categories', coalesce((
      select jsonb_agg(n.category_key order by n.category_key)
      from public.miauboxd_award_nominees n
      where n.work_id = w.id and n.year = w.year and n.moderation = 'approved'
    ), '[]'::jsonb)
  ) order by w.kind asc, w.title asc, w.id asc), '[]'::jsonb)
  into v_works
  from public.miauboxd_award_works w
  where w.year = e.year;

  return jsonb_build_object(
    'year', e.year,
    'published', e.published,
    'can_moderate', not e.published and clock_timestamp() < e.opens_at,
    'can_moderate_books_supplement',
      e.published
      and e.books_supplement_state = 'collecting'
      and clock_timestamp() < e.closes_at,
    'can_start_books_supplement',
      e.published
      and e.books_supplement_state = 'none'
      and v_best_books = 0
      and v_worst_books = 0
      and clock_timestamp() < e.closes_at,
    'can_open_books_supplement',
      e.published
      and e.books_supplement_state = 'collecting'
      and v_best_books >= 2
      and v_worst_books >= 2
      and clock_timestamp() < e.closes_at,
    'books_supplement_state', e.books_supplement_state,
    'best_book_approved_count', v_best_books,
    'worst_book_approved_count', v_worst_books,
    'items', v_items,
    'existing_works', v_works
  );
end $fn$;
revoke all on function public.miauboxd_award_pending_suggestions(integer) from public, anon, authenticated;
grant execute on function public.miauboxd_award_pending_suggestions(integer) to authenticated;

-- Admin-only safe moderation:
--   * 'rejected': always allowed (even on frozen/published editions) without touching ballot/votes.
--   * 'link_alias': links alias to an ALREADY-APPROVED nominee in p_category on a published edition
--     without creating/modifying nominees or votes.
--   * 'approved': allowed pre-publication for all categories, or for kind='book' ONLY while
--     books_supplement_state='collecting' (never mutating the 8 frozen categories).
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
  v_book_supplement_active boolean := false;
begin
  if not miauboxd_award_private.is_admin() then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  if p_decision not in ('approved', 'rejected', 'link_alias') then
    raise exception 'Invalid moderation decision' using errcode = '22023';
  end if;

  select * into e from public.miauboxd_award_editions where year = p_year for update;
  if not found then
    raise exception 'Edition not found' using errcode = '22023';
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

  -- Rejecting / archiving is always safe and never touches nominees or votes.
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

  -- Linking an alias to an ALREADY-APPROVED nominee never alters the ballot or votes.
  if p_decision = 'link_alias' then
    if p_work_id is null then
      raise exception 'Target work required for alias linking' using errcode = '22023';
    end if;
    if not exists (
      select 1 from public.miauboxd_award_nominees n
      where n.year = p_year and n.category_key = p_category
        and n.kind = v_kind and n.work_id = p_work_id and n.moderation = 'approved'
    ) then
      raise exception 'Target work is not already approved in this category' using errcode = '22023';
    end if;
    select a.work_id into v_alias_work_id
    from public.miauboxd_award_work_aliases a
    where a.year = p_year and a.kind = v_kind and a.catalog_id = p_catalog_id;
    if v_alias_work_id is not null and v_alias_work_id <> p_work_id then
      raise exception 'Catalog alias already belongs to another work' using errcode = '22023';
    end if;
    perform set_config('miauboxd.award_safe_alias_link', 'on', true);
    insert into public.miauboxd_award_work_aliases(work_id, year, kind, catalog_id)
    values (p_work_id, p_year, v_kind, p_catalog_id)
    on conflict (year, kind, catalog_id) do nothing;
    perform set_config('miauboxd.award_safe_alias_link', 'off', true);

    update public.miauboxd_award_suggestions s
      set moderation = 'approved'
    where s.year = p_year
      and s.category_key = p_category
      and s.moderation = 'pending'
      and s.catalog_id = p_catalog_id;
    get diagnostics v_updated = row_count;
    return jsonb_build_object(
      'decision', 'link_alias',
      'work_id', p_work_id,
      'updated_suggestions', v_updated,
      'deduplicated', true
    );
  end if;

  -- Full approval into the ballot: allowed pre-publication, or for books only
  -- during an active books_supplement_state = 'collecting' window.
  v_book_supplement_active :=
    e.published
    and e.books_supplement_state = 'collecting'
    and v_kind = 'book'
    and clock_timestamp() < e.closes_at;
  if (e.published and not v_book_supplement_active)
    or (not e.published and clock_timestamp() >= e.opens_at) then
    raise exception 'Edition frozen or voting already open' using errcode = '22023';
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
      (case when v_book_supplement_active then e.closes_at else e.opens_at end at time zone 'America/Sao_Paulo')::date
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

-- Admin-only RPC: start collecting book supplement nominees (best_book & worst_book)
-- on an already-published edition that has zero approved books.
create or replace function public.miauboxd_award_start_books_supplement(p_year integer)
returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare
  e public.miauboxd_award_editions%rowtype;
begin
  if not miauboxd_award_private.is_admin() then
    raise exception 'Admin access required' using errcode = '42501';
  end if;
  select * into e from public.miauboxd_award_editions where year = p_year for update;
  if not found or not e.published or clock_timestamp() >= e.closes_at then
    raise exception 'Edition not eligible for book supplement' using errcode = '22023';
  end if;
  if e.books_supplement_state <> 'none' then
    raise exception 'Book supplement already started or open' using errcode = '22023';
  end if;
  update public.miauboxd_award_editions
    set books_supplement_state = 'collecting'
  where year = p_year;
  return jsonb_build_object('year', p_year, 'books_supplement_state', 'collecting');
end $fn$;
revoke all on function public.miauboxd_award_start_books_supplement(integer) from public, anon, authenticated;
grant execute on function public.miauboxd_award_start_books_supplement(integer) to authenticated;

-- Admin-only RPC: open book supplement voting strictly after >= 2 approved
-- nominees exist in BOTH best_book and worst_book, freezing the book ballot.
create or replace function public.miauboxd_award_open_books_supplement(p_year integer)
returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare
  e public.miauboxd_award_editions%rowtype;
  v_best_books integer;
  v_worst_books integer;
begin
  if not miauboxd_award_private.is_admin() then
    raise exception 'Admin access required' using errcode = '42501';
  end if;
  select * into e from public.miauboxd_award_editions where year = p_year for update;
  if not found or not e.published or e.books_supplement_state <> 'collecting' or clock_timestamp() >= e.closes_at then
    raise exception 'Book supplement is not in collecting state' using errcode = '22023';
  end if;
  select count(*) into v_best_books
  from public.miauboxd_award_nominees n
  where n.year = p_year and n.category_key = 'best_book' and n.moderation = 'approved';
  select count(*) into v_worst_books
  from public.miauboxd_award_nominees n
  where n.year = p_year and n.category_key = 'worst_book' and n.moderation = 'approved';
  if v_best_books < 2 or v_worst_books < 2 then
    raise exception 'Requires at least 2 approved nominees in best_book and worst_book' using errcode = '22023';
  end if;
  update public.miauboxd_award_editions
    set books_supplement_state = 'open'
  where year = p_year;
  return jsonb_build_object(
    'year', p_year,
    'books_supplement_state', 'open',
    'best_book_approved_count', v_best_books,
    'worst_book_approved_count', v_worst_books
  );
end $fn$;
revoke all on function public.miauboxd_award_open_books_supplement(integer) from public, anon, authenticated;
grant execute on function public.miauboxd_award_open_books_supplement(integer) to authenticated;

-- Idempotently allow POST on the two new supplement RPCs for the Miauboxd OAuth app.
do $oauth$
declare
  body text;
  anchor constant text := '  -- MIAUBOXD_AWARD_MODERATION_OAUTH_SCOPE_V1';
  marker constant text := '-- MIAUBOXD_AWARD_BOOKS_SUPPLEMENT_OAUTH_SCOPE_V1';
  routes constant text := $routes$
  -- MIAUBOXD_AWARD_BOOKS_SUPPLEMENT_OAUTH_SCOPE_V1
  if current_setting('request.method', true) = 'POST'
    and route in (
      '/rpc/miauboxd_award_start_books_supplement',
      '/rpc/miauboxd_award_open_books_supplement'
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
    or position('/rpc/miauboxd_award_start_books_supplement' in body) > 0
    or position('/rpc/miauboxd_award_open_books_supplement' in body) > 0
    or length(body) - length(replace(body, anchor, '')) <> length(anchor) then
    raise exception 'Unexpected OAuth pre-request hook; abort';
  end if;
  execute replace(body, anchor, routes || anchor);
end $oauth$;

notify pgrst, 'reload schema';
commit;
