-- Disposable fixture only: pilot publication is permitted when opening arrives.
begin;
insert into public.miauboxd_award_editions(year,rules,opens_at,closes_at)
 values(2026,'Pilot opening fixture',clock_timestamp()-interval '1 minute',clock_timestamp()+interval '1 hour');
insert into public.miauboxd_award_works(id,year,kind,title,release_date,evidence_url)
 values('57000000-0000-0000-0000-000000000003',2026,'film','Fixture pilot','2026-01-01','https://example.invalid/pilot');
insert into public.miauboxd_award_work_aliases(work_id,year,kind,catalog_id)
 values('57000000-0000-0000-0000-000000000003',2026,'film','tmdb:movie:3');
insert into public.miauboxd_award_nominees(year,category_key,kind,work_id,moderation)
 values(2026,'best_film','film','57000000-0000-0000-0000-000000000003','approved');
update public.miauboxd_award_editions set published=true where year=2026;
set local role anon;
do $test$ begin
 if public.miauboxd_award_current()->>'is_open' is distinct from 'true' then
  raise exception 'Pilot ballot not open';
 end if;
end $test$;
reset role;
rollback;
