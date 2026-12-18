-- Requires batch_58_price_alerts.sql and existing Android push infrastructure.
-- No dispatch or cron activation is performed here.
begin;

alter table public.miauboxd_android_push_jobs
 drop constraint miauboxd_android_push_jobs_kind_check;
alter table public.miauboxd_android_push_jobs
 add constraint miauboxd_android_push_jobs_kind_check check (kind between 0 and 7);

-- Revalidate the watch, the notice, expiration and unread state both when
-- collecting and immediately before obtaining the FCM token.
create or replace function public.miauboxd_price_push_visible(p_notice uuid,p_user uuid)
returns boolean language sql stable security invoker set search_path = '' as $$
 select exists (
   select 1
   from public.miauboxd_price_notices n
   join public.miauboxd_price_watches w on w.user_id=n.user_id and w.app_id=n.app_id
   where n.id=p_notice and n.user_id=p_user and not n.seen and w.enabled
     and n.created_at>now()-interval '30 minutes'
     and (n.expires_at is null or n.expires_at>now())
     and (case when w.target_cents is null then n.discount>0 else n.price_cents<=w.target_cents end)
 )
$$;
revoke all on function public.miauboxd_price_push_visible(uuid,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_price_push_visible(uuid,uuid) to service_role;

create or replace function public.miauboxd_android_price_push_collect()
returns integer language plpgsql security invoker set search_path = '' as $$
declare n integer;
begin
 insert into public.miauboxd_android_push_jobs
   (user_id,device_id,event_key,notice_id,kind,due_at,expires_at)
 select d.user_id,d.device_id,'price:'||p.id::text,p.id,7,p.created_at,
        p.created_at+interval '30 minutes'
 from public.miauboxd_price_notices p
 join public.miauboxd_android_push_devices d on d.user_id=p.user_id
 where p.created_at>now()-interval '30 minutes'
   and d.registered_at<=p.created_at
   and d.refreshed_at>now()-interval '30 days'
   and public.miauboxd_price_push_visible(p.id,p.user_id)
   and not exists (select 1 from public.miauboxd_android_push_jobs j
       where j.user_id=d.user_id and j.device_id=d.device_id and j.event_key='price:'||p.id::text)
 order by p.created_at,p.id,d.device_id
 limit 100
 on conflict(user_id,device_id,event_key) do nothing;
 get diagnostics n=row_count;
 return n;
end
$$;
revoke all on function public.miauboxd_android_price_push_collect() from public,anon,authenticated;
grant execute on function public.miauboxd_android_price_push_collect() to service_role;

-- Preserve existing social delivery checks without copying their rules.
create or replace function public.miauboxd_android_push_target_v2(p_job bigint,p_claim uuid)
returns table(user_id uuid,device_id uuid,token text,event_key text,kind smallint,expires_at timestamptz)
language sql stable security invoker set search_path = '' as $$
 select old.user_id,old.device_id,old.token,old.event_key,old.kind,old.expires_at
 from public.miauboxd_android_push_target(p_job,p_claim) old
 where old.kind<>7
 union all
 select j.user_id,j.device_id,d.token,j.event_key,j.kind,
        least(j.expires_at,coalesce(n.expires_at,j.expires_at))
 from public.miauboxd_android_push_jobs j
 join public.miauboxd_android_push_devices d on d.user_id=j.user_id and d.device_id=j.device_id
 join public.miauboxd_price_notices n on n.id=j.notice_id and n.user_id=j.user_id
 where j.job_id=p_job and j.claim_id=p_claim and j.kind=7 and j.state='sending'
   and j.lease_until>now() and j.expires_at>now()
   and j.event_key='price:'||n.id::text
   and d.registered_at<=n.created_at and d.refreshed_at>now()-interval '30 days'
   and public.miauboxd_price_push_visible(n.id,j.user_id)
$$;
revoke all on function public.miauboxd_android_push_target_v2(bigint,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_android_push_target_v2(bigint,uuid) to service_role;
commit;
