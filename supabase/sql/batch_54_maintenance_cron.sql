begin;
-- Maintenance is independent of Web Push activation. Keep successful event
-- identities for 30 days, and remove only expired public cache records.
select cron.schedule('miauboxd-maintenance','17 3 * * *',$job$
  delete from public.miau_catalog_cache where expires_at < now()-interval '1 day';
  delete from public.miau_catalog_quota where day < (now() at time zone 'UTC')::date-7;
  delete from public.miau_web_push_jobs where expires_at < now()-interval '30 days';
$job$);
select cron.schedule('miauboxd-web-push','*/5 * * * *',$job$
  select net.http_post(
    url:='https://gpdlrimrskohvgcanuod.supabase.co/functions/v1/miau-web-push',
    headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||decrypted_secret),
    body:='{}'::jsonb,timeout_milliseconds:=90000)
  from vault.decrypted_secrets
  where name='miauboxd_push_dispatch_token' and decrypted_secret ~ '^[a-f0-9]{64}$'
$job$);
select cron.alter_job(job_id:=jobid,active:=false) from cron.job where jobname='miauboxd-web-push';
commit;
