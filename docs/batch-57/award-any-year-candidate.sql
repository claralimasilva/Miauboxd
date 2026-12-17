-- Incremental candidate for the already-installed Batch 57 schema.
-- No production execution until isolated tests pass. Preserve edition year as FK.
begin;
do $eligibility$
declare constraint_name text;
begin
  select conname into strict constraint_name
  from pg_constraint
  where conrelid = 'public.miauboxd_award_works'::regclass
    and contype = 'c'
    and pg_get_constraintdef(oid) like '%EXTRACT(year FROM release_date)%'
    and pg_get_constraintdef(oid) like '%= year%';
  execute format('alter table public.miauboxd_award_works drop constraint %I', constraint_name);
end $eligibility$;
alter table public.miauboxd_award_works
  add constraint award_work_release_not_after_edition
  check (extract(year from release_date)::integer <= year);
create or replace function public.miauboxd_award_current()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select coalesce((select jsonb_build_object(
    'year', e.year, 'rules', e.rules, 'opens_at', e.opens_at, 'closes_at', e.closes_at,
    'is_open', statement_timestamp() >= e.opens_at and statement_timestamp() < e.closes_at,
    'has_results', exists(select 1 from public.miauboxd_award_publications p where p.year=e.year),
    'nominees', coalesce((select jsonb_agg(jsonb_build_object(
       'work_id', w.id, 'category', n.category_key, 'title', w.title,
       'release_year', extract(year from w.release_date)::integer, 'poster', w.poster_url) order by w.title, w.id)
       from public.miauboxd_award_nominees n join public.miauboxd_award_works w on w.id = n.work_id
       where n.year = e.year and n.moderation = 'approved'), '[]'::jsonb))
    from public.miauboxd_award_editions e where e.published order by e.year desc limit 1), 'null'::jsonb)
$$;

notify pgrst, 'reload schema';
commit;
