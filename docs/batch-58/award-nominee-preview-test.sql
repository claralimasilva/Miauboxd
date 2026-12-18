-- Disposable fixture: preview must neither publish the ballot nor freeze nominations.
begin;
insert into public.miauboxd_award_editions(year,rules,opens_at,closes_at)
 values(2026,'Preview fixture',clock_timestamp()+interval '1 hour',clock_timestamp()+interval '2 hours');
insert into public.miauboxd_award_works(id,year,kind,title,release_date,evidence_url)
 values('58000000-0000-0000-0000-000000000001',2026,'film','Approved film','2026-01-01','https://example.invalid/approved'),
 ('58000000-0000-0000-0000-000000000002',2026,'film','Pending film','2026-01-01','https://example.invalid/pending');
insert into public.miauboxd_award_work_aliases(work_id,year,kind,catalog_id)
 values('58000000-0000-0000-0000-000000000001',2026,'film','tmdb:movie:11'),
 ('58000000-0000-0000-0000-000000000002',2026,'film','tmdb:movie:12');
insert into public.miauboxd_award_nominees(year,category_key,kind,work_id,moderation)
 values(2026,'best_film','film','58000000-0000-0000-0000-000000000001','approved'),
 (2026,'best_film','film','58000000-0000-0000-0000-000000000002','pending');
update public.miauboxd_award_editions set nominees_visible=true where year=2026;
set local role anon;
do $test$
declare payload jsonb;
begin
 if public.miauboxd_award_current() <> 'null'::jsonb then
 raise exception 'Legacy clients must continue seeing an unpublished edition as unavailable';
 end if;
 payload:=public.miauboxd_award_current_v2();
 if payload->>'is_open' is distinct from 'false'
 or payload->>'nominations_open' is distinct from 'true'
 or payload->>'has_results' is distinct from 'false'
 or jsonb_array_length(payload->'nominees') is distinct from 1
 or payload->'nominees'->0->>'title' is distinct from 'Approved film' then
 raise exception 'Preview payload incorrect';
 end if;
 if exists(select 1 from public.miauboxd_award_nominees where moderation<>'approved') then raise exception 'Pending candidate leaked'; end if;
end $test$;
reset role;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001"}',true);
do $test$
begin
 if not public.miauboxd_award_suggest(2026,'best_film','tmdb:movie:13','Another film') then
 raise exception 'Preview froze suggestions';
 end if;
end $test$;
reset role;
update public.miauboxd_award_editions set opens_at=clock_timestamp()-interval '1 minute' where year=2026;
set local role anon;
do $test$ begin
 if public.miauboxd_award_current_v2()->>'is_open' is distinct from 'false'
 or public.miauboxd_award_current_v2()->>'nominations_open' is distinct from 'false' then
 raise exception 'Preview incorrectly opened an unpublished ballot'; end if;
end $test$;
reset role;
rollback;
