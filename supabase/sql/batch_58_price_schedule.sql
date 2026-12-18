-- Install disabled. Enable only after ITAD approval/probe, Android push
-- readiness, app builds and the MIAU_PRICE_ALERTS_ENABLED Edge secret.
-- The dedicated Vault credential is resolved at execution time.
begin;
do $schedule$
declare job bigint;
begin
  select jobid into job from cron.job where jobname='miauboxd-price-alerts';
  if job is not null then
    raise exception 'price alert schedule already exists; inspect it before replacing';
  end if;
  job := cron.schedule('miauboxd-price-alerts','17 * * * *',$job$
    select net.http_post(
      url:='https://gpdlrimrskohvgcanuod.supabase.co/functions/v1/miau-catalog',
      headers:=jsonb_build_object('Content-Type','application/json',
        'x-miau-job','price-alerts','Authorization','Bearer '||v.decrypted_secret),
      body:='{}'::jsonb,
      timeout_milliseconds:=60000
    )
    from vault.decrypted_secrets v
    where v.name='miauboxd_price_dispatch_token'
      and exists(select 1 from public.miauboxd_price_dispatch_config where singleton and enabled)
      and exists(select 1 from public.miauboxd_price_watches where enabled);
  $job$);
  perform cron.alter_job(job, active:=false);
end $schedule$;
commit;
