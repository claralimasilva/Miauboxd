-- Expose approved nominees without freezing suggestions or opening voting.
-- Preserve legacy RPC: older APKs use a null edition to enable nominations.
begin;
alter table public.miauboxd_award_editions
 add column if not exists nominees_visible boolean not null default false;
drop policy if exists awards_public_editions on public.miauboxd_award_editions;
create policy awards_public_editions on public.miauboxd_award_editions
 for select to anon,authenticated using (published or nominees_visible);
drop policy if exists awards_public_nominees on public.miauboxd_award_nominees;
create policy awards_public_nominees on public.miauboxd_award_nominees
 for select to anon,authenticated using (moderation='approved' and exists(
 select 1 from public.miauboxd_award_editions e
 where e.year=miauboxd_award_nominees.year and (e.published or e.nominees_visible)));
create or replace function public.miauboxd_award_current_v2()
returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce((select jsonb_build_object(
 'year',e.year,'rules',e.rules,'opens_at',e.opens_at,'closes_at',e.closes_at,
 'is_open',e.published and statement_timestamp()>=e.opens_at and statement_timestamp()<e.closes_at,
 'nominations_open',not e.published and statement_timestamp()<e.opens_at,
 'has_results',exists(select 1 from public.miauboxd_award_publications p where p.year=e.year),
 'nominees',coalesce((select jsonb_agg(jsonb_build_object(
 'work_id',w.id,'category',n.category_key,'title',w.title,'origin',n.origin,
 'release_year',extract(year from w.release_date)::integer,'poster',w.poster_url) order by w.title,w.id)
 from public.miauboxd_award_nominees n join public.miauboxd_award_works w on w.id=n.work_id
 where n.year=e.year and n.moderation='approved'),'[]'::jsonb))
 from public.miauboxd_award_editions e where e.published or e.nominees_visible order by e.year desc limit 1),'null'::jsonb)
$$;
revoke all on function public.miauboxd_award_current_v2() from public,anon,authenticated;
grant execute on function public.miauboxd_award_current_v2() to anon,authenticated;
-- Only the reviewed pilot slate is approved for early display. Do not publish the ballot.
update public.miauboxd_award_editions set nominees_visible=true
 where year=2026 and not published and opens_at='2026-12-23 03:00:00+00'::timestamptz
 and exists(select 1 from public.miauboxd_award_nominees where year=2026 and moderation='approved');
commit;
