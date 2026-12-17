-- Disposable local test, never run against production.
-- Requires auth_fixture.sql + fixture for auth.jwt(), service_role and
-- miau_oauth_private.app_allowed, then both candidate schema files.
begin;
-- Future opening permits publication; past fixture releases are eligible.
insert into public.miauboxd_award_editions(year,rules,opens_at,closes_at)
values (2027,'Test rules',clock_timestamp()+interval '1 hour',clock_timestamp()+interval '2 hours');
insert into public.miauboxd_award_works(id,year,kind,title,release_date,evidence_url)
values ('57000000-0000-0000-0000-000000000001',2027,'film','Fixture A','2027-01-01','https://example.invalid/a'),
 ('57000000-0000-0000-0000-000000000002',2027,'film','Fixture B','2025-01-01','https://example.invalid/b');
insert into public.miauboxd_award_work_aliases(work_id,year,kind,catalog_id)
values ('57000000-0000-0000-0000-000000000001',2027,'film','tmdb:movie:1'),
 ('57000000-0000-0000-0000-000000000002',2027,'film','tmdb:movie:2');
insert into public.miauboxd_award_nominees(year,category_key,kind,work_id,moderation)
values (2027,'best_film','film','57000000-0000-0000-0000-000000000001','approved'),
 (2027,'best_film','film','57000000-0000-0000-0000-000000000002','approved');
-- Use a fixture calendar relative to the test runner. Release date must be
-- at or before opening, so temporarily choose the runner's year if different.
-- Publication test runs only once the fixed 2027 release dates are eligible;
-- set the fixture opening at least Jan 2 2027 instead of depending on date.
update public.miauboxd_award_editions
set opens_at = greatest(opens_at, '2027-01-02T03:00:00Z'::timestamptz),
 closes_at = greatest(closes_at, '2027-01-03T03:00:00Z'::timestamptz)
where year=2027;
set local role anon;
do $$ begin
 if public.miauboxd_award_current() <> 'null'::jsonb then raise exception 'Draft leaked'; end if;
end $$;
reset role;
update public.miauboxd_award_editions set published=true where year=2027;
set local role anon;
do $old_release$ begin
 if not exists (select 1 from jsonb_array_elements(public.miauboxd_award_current()->'nominees') n where n->>'title'='Fixture B' and n->>'release_year'='2025') then raise exception 'Older work missing or edition year substituted'; end if;
end $old_release$;
reset role;
do $$ begin
 begin
  update public.miauboxd_award_works set title='Tampered' where year=2027;
  raise exception 'Fixture unexpectedly mutable' using errcode='XX000';
 exception when raise_exception then null; end;
end $$;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001"}',true);
do $$ begin
 begin
  perform public.miauboxd_award_cast_vote(2027,'best_film','57000000-0000-0000-0000-000000000001');
  raise exception 'Early vote accepted' using errcode='XX000';
 exception when invalid_parameter_value then null; end;
end $$;
reset role;
-- Simulate passage of time as fixture owner only, never grant this to app roles.
alter table public.miauboxd_award_editions disable trigger award_freeze_edition;
update public.miauboxd_award_editions set opens_at=clock_timestamp()-interval '1 hour',
 closes_at=clock_timestamp()+interval '1 hour' where year=2027;
alter table public.miauboxd_award_editions enable trigger award_freeze_edition;
set local role authenticated;
select public.miauboxd_award_cast_vote(2027,'best_film','57000000-0000-0000-0000-000000000001');
select public.miauboxd_award_cast_vote(2027,'best_film','57000000-0000-0000-0000-000000000001');
do $$ begin
 if (select count(*) from public.miauboxd_award_votes)<>1 then raise exception 'Duplicate vote'; end if;
 begin
  perform public.miauboxd_award_cast_vote(2027,'best_game','57000000-0000-0000-0000-000000000001');
  raise exception 'Wrong category accepted' using errcode='XX000';
 exception when invalid_parameter_value then null; end;
end $$;
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000002"}',true);
do $$ begin
 if exists(select 1 from public.miauboxd_award_votes) then raise exception 'Other votes leaked'; end if;
end $$;
select public.miauboxd_award_cast_vote(2027,'best_film','57000000-0000-0000-0000-000000000002');
select public.miauboxd_award_cast_vote(2027,'best_game',null);
reset role;
alter table public.miauboxd_award_editions disable trigger award_freeze_edition;
update public.miauboxd_award_editions set opens_at=clock_timestamp()-interval '2 hours',
 closes_at=clock_timestamp()-interval '1 hour' where year=2027;
alter table public.miauboxd_award_editions enable trigger award_freeze_edition;
set local role authenticated;
do $$ begin
 begin
  perform public.miauboxd_award_cast_vote(2027,'best_film','57000000-0000-0000-0000-000000000002');
  raise exception 'Late vote accepted' using errcode='XX000';
 exception when invalid_parameter_value then null; end;
 begin
  perform public.miauboxd_award_tally(2027);
  raise exception 'Private tally accessible' using errcode='XX000';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ declare a jsonb; b jsonb; film jsonb; game jsonb; begin
 a:=public.miauboxd_award_tally(2027); b:=public.miauboxd_award_tally(2027);
 if a<>b then raise exception 'Tally not idempotent'; end if;
 select x into film from jsonb_array_elements(a) x where x->>'category'='best_film';
 select x into game from jsonb_array_elements(a) x where x->>'category'='best_game';
 if (film->>'total')::int<>2 or
 (select count(*) from jsonb_array_elements(film->'nominees') n where (n->>'winner')::boolean)<>2
 then raise exception 'Tie not counted'; end if;
 if (game->>'total')::int<>0 then raise exception 'Abstention counted'; end if;
end $$;
-- The tally is still private until an explicit operator publication.
set local role anon;
do $publication$ begin
 if exists(select 1 from public.miauboxd_award_publications) then
   raise exception 'Unpublished results leaked';
 end if;
end $publication$;
reset role;
set local role service_role;
insert into public.miauboxd_award_publications(year) values(2027);
reset role;
set local role anon;
do $publication$ declare result jsonb; begin
 select categories into result from public.miauboxd_award_publications where year=2027;
 if jsonb_array_length(result) is distinct from 8 then raise exception 'Missing publication'; end if;
 if result::text like '%user_id%' then raise exception 'Private identity leaked'; end if;
 if public.miauboxd_award_notice()->>'phase' is distinct from 'results' then
   raise exception 'Published result notice missing';
 end if;
 if public.miauboxd_award_current()->>'has_results' is distinct from 'true' then
   raise exception 'Published result highlight missing';
 end if;
end $publication$;
reset role;
rollback;
