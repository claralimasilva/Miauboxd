-- Disabled pilot. Apply after ledger.sql in a disposable database only.
begin;
create table miauboxd_estante.rate_buckets (
  route text not null,
  minute_epoch bigint not null,
  rate_key text not null,
  used integer not null check (used > 0),
  primary key (route, minute_epoch, rate_key)
);
alter table miauboxd_estante.rate_buckets enable row level security;
revoke all on table miauboxd_estante.rate_buckets from public, anon, authenticated, service_role;

create function public.miauboxd_estante_consume(p_rate_key text, p_route text)
returns boolean language plpgsql volatile security definer set search_path = ''
as $$
declare
  route_lock integer;
  per_client integer;
  per_route integer;
  win bigint;
  recorded_min bigint;
  current_global integer;
  current_client integer;
begin
  if p_rate_key is null or pg_catalog.length(p_rate_key) <> 68
     or (p_rate_key collate "C") !~ '^net:[0-9a-f]{64}$' then return false; end if;
  case p_route
    when 'pair_start'   then route_lock:=1; per_client:=3;  per_route:=24;
    when 'pair_poll'    then route_lock:=2; per_client:=30; per_route:=180;
    when 'pair_confirm' then route_lock:=3; per_client:=5;  per_route:=30;
    when 'pair_revoke'  then route_lock:=4; per_client:=10; per_route:=60;
    when 'begin'        then route_lock:=5; per_client:=8;  per_route:=48;
    when 'finalize'     then route_lock:=6; per_client:=8;  per_route:=48;
    when 'list'         then route_lock:=7; per_client:=30; per_route:=180;
    when 'download'     then route_lock:=8; per_client:=15; per_route:=90;
    when 'remove'       then route_lock:=9; per_client:=10; per_route:=60;
    else return false;
  end case;
  -- Under the default READ COMMITTED isolation, check both limits atomically
  -- across runtimes and admit no client row after the route's global cap.
  perform pg_catalog.pg_advisory_xact_lock(1635015741, route_lock);
  win := pg_catalog.floor(extract(epoch from pg_catalog.clock_timestamp()) / 60)::bigint;
  select minute_epoch, used into recorded_min, current_global
    from miauboxd_estante.rate_buckets
    where route=p_route and rate_key='*' order by minute_epoch desc limit 1;
  -- Keep at most one window per fixed route, with at most cap + 1 rows.
  if recorded_min is distinct from win then
    delete from miauboxd_estante.rate_buckets where route=p_route;
    current_global:=0;
  end if;
  if current_global >= per_route then return false; end if;
  select used into current_client from miauboxd_estante.rate_buckets
    where route=p_route and minute_epoch=win and rate_key=p_rate_key;
  if coalesce(current_client,0) >= per_client then return false; end if;
  insert into miauboxd_estante.rate_buckets as previous(route, minute_epoch, rate_key, used)
    values (p_route,win,'*',1), (p_route,win,p_rate_key,1)
    on conflict (route,minute_epoch,rate_key) do update set used=previous.used+1;
  return true;
end;
$$;
revoke all on function public.miauboxd_estante_consume(text,text) from public, anon, authenticated, service_role;
grant execute on function public.miauboxd_estante_consume(text,text) to service_role;
commit;
