-- Keep kind=9 friend activity pushes deliverable across transient retries.
-- miauboxd_android_push_finish(..., 'retry') advances due_at, while the event
-- revision remains expires_at - interval '15 minutes' (same invariant as kind=10).
begin;

create or replace function public.miauboxd_android_friend_activity_target(p_job bigint,p_claim uuid)
returns table(user_id uuid,device_id uuid,token text,event_key text,kind smallint,expires_at timestamptz)
language sql stable security invoker set search_path='' as $$
  select j.user_id,j.device_id,d.token,j.event_key,j.kind,j.expires_at
  from public.miauboxd_android_push_jobs j
  join public.miauboxd_android_push_devices d using(user_id,device_id)
  where j.job_id=p_job and j.claim_id=p_claim and j.kind=9 and j.state='sending'
    and j.lease_until>now() and j.expires_at>now()
    and d.refreshed_at>now()-interval '30 days'
    -- due_at moves on a retry; the activity revision is expires_at minus 15 minutes.
    and d.registered_at<=j.expires_at-interval '15 minutes'
    and split_part(j.event_key,':',2) in ('activity','post','review')
    and j.event_key=miauboxd_private.friend_activity_key(
      split_part(j.event_key,':',2),
      j.notice_id,
      j.expires_at-interval '15 minutes'
    )
    and public.miauboxd_friend_activity_eligible(
      j.notice_id,
      split_part(j.event_key,':',2),
      j.user_id
    )=j.expires_at-interval '15 minutes'
$$;

revoke all on function public.miauboxd_android_friend_activity_target(bigint,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_android_friend_activity_target(bigint,uuid) to service_role;

commit;
