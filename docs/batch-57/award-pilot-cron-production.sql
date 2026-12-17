-- Production only. pg_cron already installed, timezone GMT.
-- Retry during the opening hour, but never publish before opening, after close,
-- or when any category lacks six approved nominees. Self-remove on success.
begin;
do $job$
begin
 if current_setting('cron.timezone',true) not in ('GMT','UTC') then
  raise exception 'Unexpected cron timezone';
 end if;
 if not exists(select 1 from public.miauboxd_award_editions where year=2026 and not published
 and opens_at='2026-12-23 03:00:00+00'::timestamptz and closes_at='2026-12-30 03:00:00+00'::timestamptz) then
  raise exception 'Unexpected edition schedule';
 end if;
 if exists(select 1 from cron.job where jobname='miauboxd-awards-2026-open') then
  raise exception 'Opening job already exists';
 end if;
end $job$;
select cron.schedule('miauboxd-awards-2026-open','* 3 23 12 *',$command$
do $publish$
begin
 update public.miauboxd_award_editions e set published=true
 where e.year=2026 and not e.published and clock_timestamp()>=e.opens_at and clock_timestamp()<e.closes_at
 and not exists(select 1 from public.miauboxd_award_categories c
  where (select count(*) from public.miauboxd_award_nominees n where n.year=e.year and n.category_key=c.key and n.moderation='approved')<6);
 if exists(select 1 from public.miauboxd_award_editions where year=2026 and published) then
   perform cron.unschedule('miauboxd-awards-2026-open');
 end if;
end $publish$;
$command$);
commit;
