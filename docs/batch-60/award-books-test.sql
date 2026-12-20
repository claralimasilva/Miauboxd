-- Disposable DB only.
begin;
insert into public.miauboxd_award_editions(year,rules,opens_at,closes_at,nominees_visible)
values(2199,'Book fixture',clock_timestamp()+interval '1 hour',clock_timestamp()+interval '2 hours',true);
insert into public.miauboxd_award_works (id,year,kind,title,release_date,evidence_url)
values('57000000-0000-0000-0000-000000000099',2199,'book','Fixture book','2026-01-01','https://example.invalid');
insert into public.miauboxd_award_work_aliases(work_id,year,kind,catalog_id)
values('57000000-0000-0000-0000-000000000099',2199,'book','isbn:9786555657630');
insert into public.miauboxd_award_nominees(year,category_key,kind,work_id,moderation)
values(2199,'best_book','book','57000000-0000-0000-0000-000000000099','approved');
set local role anon;
do $$begin
 if public.miauboxd_award_current_v2()::text like '%best_book%' then raise exception 'Legacy clients received a new category'; end if;
 if (public.miauboxd_award_current_v3()->'nominees' @> '[{"category":"best_book","catalog_ids":["isbn:9786555657630"]}]') is distinct from true then raise exception 'Book absent from modern slate'; end if;
end $$;
reset role;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001"}',true);
do $$begin
 if not public.miauboxd_award_suggest(2199,'worst_book','applebooks:123','Fixture book') then raise exception 'Book suggestion missing'; end if;
 begin
  perform public.miauboxd_award_suggest(2199,'best_book','tmdb:movie:1','Wrong kind');
  raise exception 'Invalid book ID accepted';
 exception when invalid_parameter_value then null; end;
end $$;
reset role;
update public.miauboxd_award_editions set published=true where year=2199;
alter table public.miauboxd_award_editions disable trigger award_freeze_edition;
update public.miauboxd_award_editions set opens_at=clock_timestamp()-interval '1 hour',
 closes_at=clock_timestamp()+interval '1 hour' where year=2199;
alter table public.miauboxd_award_editions enable trigger award_freeze_edition;
set local role authenticated;
select public.miauboxd_award_cast_vote(2199,'best_book','57000000-0000-0000-0000-000000000099');
reset role;
alter table public.miauboxd_award_editions disable trigger award_freeze_edition;
update public.miauboxd_award_editions set opens_at=clock_timestamp()-interval '2 hours',
 closes_at=clock_timestamp()-interval '1 hour' where year=2199;
alter table public.miauboxd_award_editions enable trigger award_freeze_edition;
select public.miauboxd_award_tally(2199);
set local role service_role;
insert into public.miauboxd_award_publications(year) values(2199);
reset role;
set local role anon;
do $fixture$begin
 if (select jsonb_array_length(categories) from public.miauboxd_award_publications where year=2199) is distinct from 8 then
   raise exception 'Legacy publication no longer compatible';
 end if;
 if (select book_categories @> '[{"category":"best_book","total":1}]'
      from public.miauboxd_award_publications where year=2199) is distinct from true then
   raise exception 'Book vote is missing from publication';
 end if;
end $fixture$;
rollback;
