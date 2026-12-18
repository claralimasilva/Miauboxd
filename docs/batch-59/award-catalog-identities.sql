-- Expose only the catalog IDs of already visible, approved nominees.
begin;
grant select (work_id, year, kind, catalog_id)
 on public.miauboxd_award_work_aliases to anon,authenticated;
drop policy if exists awards_public_aliases on public.miauboxd_award_work_aliases;
create policy awards_public_aliases on public.miauboxd_award_work_aliases
 for select to anon,authenticated using (exists (
 select 1 from public.miauboxd_award_nominees n
 join public.miauboxd_award_editions e on e.year=n.year
 where n.work_id=miauboxd_award_work_aliases.work_id
 and n.year=miauboxd_award_work_aliases.year
 and n.moderation='approved' and (e.published or e.nominees_visible)));
create or replace function public.miauboxd_award_current_v2()
returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce((select jsonb_build_object(
 'year',e.year,'rules',e.rules,'opens_at',e.opens_at,'closes_at',e.closes_at,
 'is_open',e.published and statement_timestamp()>=e.opens_at and statement_timestamp()<e.closes_at,
 'nominations_open',not e.published and statement_timestamp()<e.opens_at,
 'has_results',exists(select 1 from public.miauboxd_award_publications p where p.year=e.year),
 'nominees',coalesce((select jsonb_agg(jsonb_build_object(
 'work_id',w.id,'category',n.category_key,'title',w.title,'origin',n.origin,
 'release_year',extract(year from w.release_date)::integer,'poster',w.poster_url,
 'catalog_ids',coalesce((select jsonb_agg(a.catalog_id order by a.catalog_id)
 from public.miauboxd_award_work_aliases a where a.work_id=w.id and a.year=w.year and a.kind=w.kind),'[]'::jsonb)) order by w.title,w.id)
 from public.miauboxd_award_nominees n join public.miauboxd_award_works w on w.id=n.work_id
 where n.year=e.year and n.moderation='approved'),'[]'::jsonb))
 from public.miauboxd_award_editions e where e.published or e.nominees_visible order by e.year desc limit 1),'null'::jsonb)
$$;
revoke all on function public.miauboxd_award_current_v2() from public,anon,authenticated;
grant execute on function public.miauboxd_award_current_v2() to anon,authenticated;
commit;
