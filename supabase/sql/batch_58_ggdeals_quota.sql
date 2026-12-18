-- Rolling windows: a single request is exactly one Steam App ID.
begin;
create table public.miau_ggdeals_usage (
 id bigint generated always as identity primary key,
 attempted_at timestamptz not null default clock_timestamp(),
 guest boolean not null
);
create index miau_ggdeals_usage_time on public.miau_ggdeals_usage(attempted_at);
alter table public.miau_ggdeals_usage enable row level security;
revoke all on public.miau_ggdeals_usage from public,anon,authenticated;
grant select,insert,delete on public.miau_ggdeals_usage to service_role;
grant usage,select on sequence public.miau_ggdeals_usage_id_seq to service_role;
create function public.miau_ggdeals_reserve(p_guest boolean)
returns boolean language plpgsql security invoker set search_path='' as $fn$
declare
 t timestamptz;
 hour_count bigint;
 minute_count bigint;
 guest_count bigint;
begin
 if p_guest is null then return false; end if;
 perform pg_catalog.pg_advisory_xact_lock(5813,1);
 t:=pg_catalog.clock_timestamp();
 delete from public.miau_ggdeals_usage where attempted_at<=t-interval '1 hour';
 select count(*),count(*) filter (where attempted_at>t-interval '1 minute'),
 count(*) filter(where guest)
 into hour_count,minute_count,guest_count from public.miau_ggdeals_usage;
 -- 80/800 versus provider 100/1000; guest quota is separate and smaller.
 if hour_count>=800 or minute_count>=80 or (p_guest and guest_count>=80) then return false; end if;
 insert into public.miau_ggdeals_usage(attempted_at,guest) values(t,p_guest);
 return true;
end;
$fn$;
revoke all on function public.miau_ggdeals_reserve(boolean) from public,anon,authenticated;
grant execute on function public.miau_ggdeals_reserve(boolean) to service_role;
commit;
