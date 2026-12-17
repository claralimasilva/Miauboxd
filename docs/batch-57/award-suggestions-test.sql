-- Disposable test only; rollback all fixture data.
begin;
insert into public.miauboxd_award_editions(year,rules,opens_at,closes_at)
values(2026,'Pilot test',clock_timestamp()+interval '1 hour',clock_timestamp()+interval '2 hours');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001"}',true);
do $test$
begin
 if not public.miauboxd_award_suggest(2026,'best_film','tmdb:movie:1','Test one') then raise exception 'Missing suggestion'; end if;
 if public.miauboxd_award_suggest(2026,'best_film','tmdb:movie:1','Duplicate') then raise exception 'Duplicate suggestion'; end if;
 perform public.miauboxd_award_suggest(2026,'best_film','tmdb:movie:2','Test two');
 perform public.miauboxd_award_suggest(2026,'best_film','tmdb:movie:3','Test three');
 begin
  perform public.miauboxd_award_suggest(2026,'best_film','tmdb:movie:4','Test four');
  raise exception 'Limit bypassed' using errcode='XX000';
 exception when invalid_parameter_value then null; end;
 begin
  perform public.miauboxd_award_suggest(2026,'best_game','tmdb:movie:5','Wrong kind');
  raise exception 'Wrong kind accepted' using errcode='XX000';
 exception when invalid_parameter_value then null; end;
end $test$;
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000002"}',true);
do $test$ begin
 if exists(select 1 from public.miauboxd_award_suggestions) then raise exception 'Other account leaked'; end if;
 if not public.miauboxd_award_suggest(2026,'best_film','tmdb:movie:1','Test one') then raise exception 'Independent suggestion missing'; end if;
end $test$;
reset role;
update public.miauboxd_award_editions set opens_at=clock_timestamp()-interval '1 minute' where year=2026;
set local role authenticated;
do $test$ begin
 begin
  perform public.miauboxd_award_suggest(2026,'best_film','tmdb:movie:5','Late');
  raise exception 'Late nomination accepted' using errcode='XX000';
 exception when invalid_parameter_value then null; end;
end $test$;
reset role;
rollback;
