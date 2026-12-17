-- Incremental community nomination intake. Requires award-any-year-candidate.sql.
-- No public access to proposals or draft slate. A moderator verifies and merges
-- catalog aliases into award_works/nominees before publishing the ballot.
begin;
create table public.miauboxd_award_suggestions (
  year integer not null references public.miauboxd_award_editions(year),
  category_key text not null references public.miauboxd_award_categories(key),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  catalog_id text not null check (length(catalog_id) <= 64),
  suggested_title text not null check (length(trim(suggested_title)) between 1 and 300),
  created_at timestamptz not null default clock_timestamp(),
  moderation text not null default 'pending' check (moderation in ('pending','approved','rejected')),
  primary key (year,category_key,user_id,catalog_id)
);
alter table public.miauboxd_award_suggestions enable row level security;
revoke all on public.miauboxd_award_suggestions from public,anon,authenticated,service_role;
grant select,insert(year,category_key,catalog_id,suggested_title) on public.miauboxd_award_suggestions to authenticated;
grant select,update(moderation) on public.miauboxd_award_suggestions to service_role;
create policy award_suggestion_own_read on public.miauboxd_award_suggestions for select to authenticated
using (user_id=(select auth.uid()) and not coalesce((auth.jwt()->>'is_anonymous')::boolean,false)
 and (select miau_oauth_private.app_allowed('miauboxd')));
create policy award_suggestion_own_insert on public.miauboxd_award_suggestions for insert to authenticated
with check (user_id=(select auth.uid()) and not coalesce((auth.jwt()->>'is_anonymous')::boolean,false)
 and (select miau_oauth_private.app_allowed('miauboxd')));
create function miauboxd_award_private.guard_suggestion() returns trigger
language plpgsql security definer set search_path='' as $suggestion$
declare e public.miauboxd_award_editions%rowtype; k text; n integer;
begin
 if auth.uid() is null or new.user_id<>auth.uid()
 or coalesce((auth.jwt()->>'is_anonymous')::boolean,false)
 or not coalesce(miau_oauth_private.app_allowed('miauboxd'),false) then
   raise exception 'Account not authorized' using errcode='42501';
 end if;
 select * into e from public.miauboxd_award_editions where year=new.year for update;
 if not found or e.published or clock_timestamp()>=e.opens_at then
   raise exception 'Nominations closed' using errcode='22023';
 end if;
 select kind into k from public.miauboxd_award_categories where key=new.category_key;
 if not found or not (case k
  when 'film' then new.catalog_id ~ '^(tmdb:movie:[1-9][0-9]{0,11}|imdb:tt[0-9]+)$'
  when 'series' then new.catalog_id ~ '^(tmdb:tv:[1-9][0-9]{0,11}|tvmaze:[1-9][0-9]{0,11}|imdb:tt[0-9]+)$'
  when 'anime' then new.catalog_id ~ '^(mal|anilist):[1-9][0-9]{0,11}$'
  when 'game' then new.catalog_id ~ '^(rawg|steam|igdb):[1-9][0-9]{0,11}$'
  else false end) then raise exception 'Invalid catalog identity' using errcode='22023'; end if;
 if exists(select 1 from public.miauboxd_award_suggestions s where s.year=new.year and s.category_key=new.category_key and s.user_id=new.user_id and s.catalog_id=new.catalog_id) then
   return null;
 end if;
 if exists(select 1 from public.miauboxd_award_work_aliases a join public.miauboxd_award_nominees n
 on n.work_id=a.work_id and n.year=a.year where a.year=new.year and a.catalog_id=new.catalog_id and n.category_key=new.category_key and n.moderation='approved') then
   return null;
 end if;
 select count(*) into n from public.miauboxd_award_suggestions s where s.year=new.year and s.category_key=new.category_key and s.user_id=new.user_id;
 if n>=3 then raise exception 'Nomination limit reached' using errcode='22023'; end if;
 new.created_at:=clock_timestamp(); new.moderation:='pending';
 return new;
end $suggestion$;
revoke all on function miauboxd_award_private.guard_suggestion() from public,anon,authenticated,service_role;
create trigger award_validate_suggestion before insert on public.miauboxd_award_suggestions
for each row execute function miauboxd_award_private.guard_suggestion();
create function public.miauboxd_award_suggest(p_year integer,p_category text,p_catalog_id text,p_title text)
returns boolean language plpgsql security invoker set search_path='' as $suggest$
begin
 insert into public.miauboxd_award_suggestions(year,category_key,catalog_id,suggested_title)
 values(p_year,p_category,p_catalog_id,p_title) on conflict do nothing;
 return found;
end $suggest$;
revoke all on function public.miauboxd_award_suggest(integer,text,text,text) from public,anon,authenticated,service_role;
grant execute on function public.miauboxd_award_suggest(integer,text,text,text) to authenticated;
-- Preserve the existing guard; expose only the new authenticated RPC.
do $route$
declare body text; anchor constant text := '''/rpc/miauboxd_award_cast_vote''';
begin
 select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) into body;
 if position(anchor in body)=0 or position('''/rpc/miauboxd_award_suggest''' in body)>0 then
 raise exception 'Unexpected OAuth guard; review before migration'; end if;
 execute replace(body,anchor,anchor||', ''/rpc/miauboxd_award_suggest''');
end $route$;
-- Track the source on the public approved slate without exposing the submitter.
alter table public.miauboxd_award_nominees add column origin text not null default 'community'
 check (origin in ('award','rating','community'));
create or replace function public.miauboxd_award_current()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select coalesce((select jsonb_build_object(
    'year', e.year, 'rules', e.rules, 'opens_at', e.opens_at, 'closes_at', e.closes_at,
    'is_open', statement_timestamp() >= e.opens_at and statement_timestamp() < e.closes_at,
    'has_results', exists(select 1 from public.miauboxd_award_publications p where p.year=e.year),
    'nominees', coalesce((select jsonb_agg(jsonb_build_object(
       'work_id', w.id, 'category', n.category_key, 'title', w.title, 'origin', n.origin,
       'release_year', extract(year from w.release_date)::integer, 'poster', w.poster_url) order by w.title, w.id)
       from public.miauboxd_award_nominees n join public.miauboxd_award_works w on w.id = n.work_id
       where n.year = e.year and n.moderation = 'approved'), '[]'::jsonb))
    from public.miauboxd_award_editions e where e.published order by e.year desc limit 1), 'null'::jsonb)
$$;


notify pgrst,'reload schema';
commit;
