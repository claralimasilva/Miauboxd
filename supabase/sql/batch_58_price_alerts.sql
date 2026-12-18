-- Batch 58.13.3: private Steam/BRL alert foundation. Not a scheduler.
-- Apply only after integration tests, OAuth route review and provider authorization.
begin;

create table if not exists public.miauboxd_price_watches (
  user_id uuid not null references auth.users(id) on delete cascade,
  app_id bigint not null check (app_id between 1 and 4294967295),
  enabled boolean not null default false,
  target_cents integer check (target_cents between 0 and 999999999),
  primary key (user_id, app_id)
);

create table if not exists public.miauboxd_price_watch_state (
  user_id uuid not null,
  app_id bigint not null,
  checked_at timestamptz not null,
  target_cents integer,
  last_notified_cents integer,
  last_notice_at timestamptz,
  primary key (user_id, app_id),
  foreign key (user_id, app_id) references public.miauboxd_price_watches(user_id, app_id) on delete cascade
);

create table if not exists public.miauboxd_price_notices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  app_id bigint not null,
  price_cents integer not null check (price_cents between 0 and 999999999),
  regular_cents integer not null check (regular_cents between price_cents and 999999999),
  discount integer not null check (discount between 0 and 100),
  expires_at timestamptz,
  observed_at timestamptz not null,
  created_at timestamptz not null default now(),
  seen boolean not null default false,
  unique (user_id, app_id, observed_at),
  foreign key (user_id, app_id) references public.miauboxd_price_watches(user_id, app_id) on delete cascade
);

create index if not exists miauboxd_price_watches_app_idx
 on public.miauboxd_price_watches(app_id) where enabled;
create index if not exists miauboxd_price_notices_inbox_idx
 on public.miauboxd_price_notices(user_id, created_at desc);

alter table public.miauboxd_price_watches enable row level security;
alter table public.miauboxd_price_watch_state enable row level security;
alter table public.miauboxd_price_notices enable row level security;
revoke all on public.miauboxd_price_watches, public.miauboxd_price_watch_state, public.miauboxd_price_notices from public, anon, authenticated;
grant select, delete on public.miauboxd_price_watches to authenticated;
grant insert(user_id, app_id, enabled, target_cents), update(enabled, target_cents) on public.miauboxd_price_watches to authenticated;
grant select, delete on public.miauboxd_price_notices to authenticated;
grant update(seen) on public.miauboxd_price_notices to authenticated;
grant all on public.miauboxd_price_watches, public.miauboxd_price_watch_state, public.miauboxd_price_notices to service_role;

create policy price_watch_owner on public.miauboxd_price_watches for all to authenticated
 using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy price_watch_app on public.miauboxd_price_watches as restrictive for all to authenticated
 using ((select miau_oauth_private.app_allowed('miauboxd'))) with check ((select miau_oauth_private.app_allowed('miauboxd')));
create policy price_notice_read on public.miauboxd_price_notices for select to authenticated
 using (user_id = (select auth.uid()) and created_at > now() - interval '30 days'
   and exists (select 1 from public.miauboxd_price_watches w where w.user_id = miauboxd_price_notices.user_id and w.app_id = miauboxd_price_notices.app_id and w.enabled));
create policy price_notice_seen on public.miauboxd_price_notices for update to authenticated
 using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy price_notice_delete on public.miauboxd_price_notices for delete to authenticated
 using (user_id = (select auth.uid()));
create policy price_notice_app on public.miauboxd_price_notices as restrictive for all to authenticated
 using ((select miau_oauth_private.app_allowed('miauboxd'))) with check ((select miau_oauth_private.app_allowed('miauboxd')));

-- Service-only, fixed Steam/BRL input. No calls to an external provider here.
-- The future worker must submit a fresh, validated observation from the price
-- provider, once per app_id for all interested accounts. Invalid, expired or
-- out-of-order observations must never trigger a notification.
create or replace function public.miauboxd_price_observe(
 p_app_id bigint, p_current integer, p_regular integer, p_cut integer,
 p_checked_at timestamptz, p_expiry timestamptz default null
) returns integer
language plpgsql security invoker set search_path = '' as $$
declare
 w record;
 s public.miauboxd_price_watch_state%rowtype;
 eligible boolean;
 previous integer;
 sent integer := 0;
 inserted integer;
begin
 if p_app_id is null or p_current is null or p_regular is null or p_cut is null or p_checked_at is null
    or p_app_id not between 1 and 4294967295
    or p_current not between 0 and 999999999
    or p_regular not between p_current and 999999999
    or p_cut not between 0 and 100
    or (p_cut > 0) <> (p_current < p_regular)
    or p_checked_at > now() + interval '5 minutes'
    or p_checked_at < now() - interval '24 hours'
    or (p_expiry is not null and p_expiry <= now())
 then return 0; end if;

 -- Stable locking order avoids racing two observations for the same watch.
 for w in select * from public.miauboxd_price_watches
    where app_id = p_app_id and enabled order by user_id for update
 loop
   select * into s from public.miauboxd_price_watch_state
    where user_id = w.user_id and app_id = w.app_id;
   if found and s.checked_at >= p_checked_at then continue; end if;
   eligible := case when w.target_cents is null then p_cut > 0
                    else p_current <= w.target_cents end;
   previous := case when s.target_cents is not distinct from w.target_cents
                     then s.last_notified_cents else null end;
   if not eligible then previous := null; end if;
   if eligible and (previous is null or p_current < previous)
       and (s.last_notice_at is null or p_checked_at >= s.last_notice_at + interval '6 hours') then
     insert into public.miauboxd_price_notices(user_id,app_id,price_cents,regular_cents,discount,expires_at,observed_at)
     values(w.user_id,w.app_id,p_current,p_regular,p_cut,p_expiry,p_checked_at)
     on conflict (user_id,app_id,observed_at) do nothing;
     get diagnostics inserted = row_count;
     sent := sent + inserted;
     previous := p_current;
     s.last_notice_at := p_checked_at;
   end if;
   insert into public.miauboxd_price_watch_state(user_id,app_id,checked_at,target_cents,last_notified_cents,last_notice_at)
    values(w.user_id,w.app_id,p_checked_at,w.target_cents,previous,s.last_notice_at)
    on conflict (user_id,app_id) do update set
     checked_at=excluded.checked_at,target_cents=excluded.target_cents,
     last_notified_cents=excluded.last_notified_cents,last_notice_at=excluded.last_notice_at;
 end loop;
 return sent;
end;
$$;
revoke all on function public.miauboxd_price_observe(bigint,integer,integer,integer,timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function public.miauboxd_price_observe(bigint,integer,integer,integer,timestamptz,timestamptz) to service_role;


-- A shared, bounded queue: one check per Steam app ID across all accounts.
-- A failed attempt still consumes a slot, preventing hot retries.
create table public.miauboxd_price_poll_state (
  app_id bigint primary key check (app_id between 1 and 4294967295),
  attempted_at timestamptz not null
);
alter table public.miauboxd_price_poll_state enable row level security;
revoke all on public.miauboxd_price_poll_state from public, anon, authenticated;
grant all on public.miauboxd_price_poll_state to service_role;

create or replace function public.miauboxd_price_claim()
returns table(app_id bigint)
language plpgsql security invoker set search_path = '' as $$
declare
 slots integer;
begin
 -- Serialize claims across Edge instances, not just within a process.
 if not pg_catalog.pg_try_advisory_xact_lock(583013) then return; end if;
 select greatest(0, least(2, 20 - count(*)::integer)) into slots
 from public.miauboxd_price_poll_state
 where attempted_at > now() - interval '24 hours';
 if slots = 0 then return; end if;
 return query
 with due as (
   select w.app_id as game
   from public.miauboxd_price_watches w
   left join public.miauboxd_price_poll_state p on p.app_id = w.app_id
   where w.enabled
     and (p.attempted_at is null or p.attempted_at <= now() - interval '24 hours')
   group by w.app_id, p.attempted_at
   order by p.attempted_at asc nulls first, w.app_id
   limit slots
 ), claimed as (
   insert into public.miauboxd_price_poll_state as poll(app_id,attempted_at)
   select game, now() from due
   on conflict on constraint miauboxd_price_poll_state_pkey do update
     set attempted_at = excluded.attempted_at
   returning poll.app_id
 )
 select claimed.app_id from claimed;
end;
$$;
revoke all on function public.miauboxd_price_claim() from public,anon,authenticated;
grant execute on function public.miauboxd_price_claim() to service_role;

-- Bound each account's watchlist so a single account cannot create an
-- arbitrarily large subscription set. Disabled watches count towards the cap.
create or replace function public.miauboxd_price_watch_limit()
returns trigger language plpgsql security invoker set search_path = '' as $$
begin
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.user_id::text, 5813));
 if (select count(*) from public.miauboxd_price_watches w where w.user_id = new.user_id) >= 100 then
   raise exception 'price_watch_limit' using errcode = '23514';
 end if;
 return new;
end;
$$;
revoke all on function public.miauboxd_price_watch_limit() from public, anon, authenticated;
create trigger price_watch_limit before insert on public.miauboxd_price_watches
 for each row execute function public.miauboxd_price_watch_limit();

commit;
