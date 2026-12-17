-- Batch 57.4 candidate. Apply after voting candidate in isolated validation.
begin;
create table public.miauboxd_award_publications (
  year integer primary key references public.miauboxd_award_tallies(year),
  published_at timestamptz not null default clock_timestamp(),
  categories jsonb not null check (jsonb_typeof(categories) = 'array')
);
alter table public.miauboxd_award_publications enable row level security;
revoke all on public.miauboxd_award_publications from public, anon, authenticated, service_role;
grant select on public.miauboxd_award_publications to anon, authenticated, service_role;
grant insert (year) on public.miauboxd_award_publications to service_role;
create policy award_public_results on public.miauboxd_award_publications
for select to anon, authenticated using (true);
-- Build the public payload from the private tally, never from user input.
create function miauboxd_award_private.prepare_publication() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare e public.miauboxd_award_editions%rowtype; tally jsonb;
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
    into new.categories from jsonb_array_elements(tally) cat;
  if new.categories is null or jsonb_array_length(new.categories) <> 8 then
    raise exception 'Incomplete tally';
  end if;
  new.published_at := clock_timestamp();
  return new;
end $$;
revoke all on function miauboxd_award_private.prepare_publication() from public, anon, authenticated;
create trigger award_prepare_publication before insert on public.miauboxd_award_publications
for each row execute function miauboxd_award_private.prepare_publication();
-- No public insert/update/delete; no automatic publishing. After reviewing a
-- closed edition, operator can insert only its year; duplicate is a no-op.
create or replace function public.miauboxd_award_current()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select coalesce((select jsonb_build_object(
    'year', e.year, 'rules', e.rules, 'opens_at', e.opens_at, 'closes_at', e.closes_at,
    'is_open', statement_timestamp() >= e.opens_at and statement_timestamp() < e.closes_at,
    'has_results', exists(select 1 from public.miauboxd_award_publications p where p.year=e.year),
    'nominees', coalesce((select jsonb_agg(jsonb_build_object(
       'work_id', w.id, 'category', n.category_key, 'title', w.title,
       'release_year', w.year, 'poster', w.poster_url) order by w.title, w.id)
       from public.miauboxd_award_nominees n join public.miauboxd_award_works w on w.id = n.work_id
       where n.year = e.year and n.moderation = 'approved'), '[]'::jsonb))
    from public.miauboxd_award_editions e where e.published order by e.year desc limit 1), 'null'::jsonb)
$$;

-- Public lifecycle metadata: no personal information, slate or vote counts.
create function public.miauboxd_award_notice() returns jsonb
language sql stable security invoker set search_path = '' as $notice$
  select coalesce((select jsonb_build_object('year',e.year,'phase',
    case when exists(select 1 from public.miauboxd_award_publications p where p.year=e.year)
      then 'results'
      when statement_timestamp() >= e.closes_at then 'closed'
      when statement_timestamp() < e.opens_at then 'upcoming'
      when statement_timestamp() >= e.closes_at - interval '3 days' then 'deadline'
      else 'open' end)
    from public.miauboxd_award_editions e where e.published order by e.year desc limit 1), 'null'::jsonb)
$notice$;
revoke all on function public.miauboxd_award_notice() from public, anon, authenticated;
grant execute on function public.miauboxd_award_notice() to anon, authenticated;
commit;
