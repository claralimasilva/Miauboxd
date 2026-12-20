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
 if not (public.miauboxd_award_current_v3()->'nominees' @> '[{"category":"best_book","catalog_ids":["isbn:9786555657630"]}]') then raise exception 'Book absent from modern slate'; end if;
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
rollback;
