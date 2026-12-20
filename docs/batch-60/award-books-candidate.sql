-- Candidate only: no edition, nominees, or live voting are modified.
begin;
alter table public.miauboxd_award_categories
 drop constraint miauboxd_award_categories_kind_check,
 add check (kind in ('film','series','anime','game','book'));
alter table public.miauboxd_award_works
 drop constraint miauboxd_award_works_kind_check,
 add check (kind in ('film','series','anime','game','book'));
alter table public.miauboxd_award_work_aliases
 drop constraint miauboxd_award_work_aliases_catalog_id_check,
 add check (case when kind='book' then catalog_id ~ '^(isbn:(978|979)[0-9]{10}|openlibrary:/works/OL[0-9]{1,12}W|google:[A-Za-z0-9_-]{1,40}|applebooks:[1-9][0-9]{0,11})$'
 else catalog_id ~ '^(imdb:tt[0-9]+|(tmdb:movie|tmdb:tv|tvmaze|mal|anilist|rawg|steam|igdb|trakt:movie|trakt:show):[1-9][0-9]{0,11})$' end);
insert into public.miauboxd_award_categories(key,kind,prize)
 values ('best_book','book','gold'),('worst_book','book','hairball');
create or replace function miauboxd_award_private.guard_suggestion() returns trigger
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
  when 'book' then new.catalog_id ~ '^(isbn:(978|979)[0-9]{10}|openlibrary:/works/OL[0-9]{1,12}W|google:[A-Za-z0-9_-]{1,40}|applebooks:[1-9][0-9]{0,11}) then raise exception 'Invalid catalog identity' using errcode='22023'; end if;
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


-- Legacy clients cannot decode new category keys.
do $legacy$
declare f regprocedure; definition text; anchor constant text:='n.year = e.year and n.moderation';
begin
 foreach f in array array['public.miauboxd_award_current()'::regprocedure,'public.miauboxd_award_current_v2()'::regprocedure] loop
  select pg_get_functiondef(f) into definition;
  if position(anchor in definition)=0 then
    if position('n.year=e.year and n.moderation' in definition)=0 then
      raise exception 'Unexpected award slate definition';
    end if;
    execute replace(definition,'n.year=e.year and n.moderation','n.year=e.year and n.kind<>''book'' and n.moderation');
  else
    execute replace(definition,anchor,'n.year = e.year and n.kind<>''book'' and n.moderation');
  end if;
 end loop;
end $legacy$;
create function public.miauboxd_award_current_v3()
returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce((select jsonb_build_object(
 'books_enabled',not e.published or exists(select 1 from public.miauboxd_award_nominees bn where bn.year=e.year and bn.kind='book' and bn.moderation='approved'),'year',e.year,'rules',e.rules,'opens_at',e.opens_at,'closes_at',e.closes_at,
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
revoke all on function public.miauboxd_award_current_v3() from public,anon,authenticated;
grant execute on function public.miauboxd_award_current_v3() to anon,authenticated;


-- Additive column: old app versions continue to request exactly eight categories.
alter table public.miauboxd_award_publications add column book_categories jsonb
 not null default '[]'::jsonb check (jsonb_typeof(book_categories)='array');
create or replace function miauboxd_award_private.prepare_publication() returns trigger
language plpgsql security invoker set search_path = '' as $$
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
end $$;
revoke all on function miauboxd_award_private.prepare_publication() from public, anon, authenticated;

notify pgrst,'reload schema';
commit;
