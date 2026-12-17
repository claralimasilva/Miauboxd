-- Run only after the FCM Edge function, dispatch secret and SQL are deployed.
-- The job is disabled until real-device readiness is verified.
begin;
select cron.schedule('miauboxd-android-social-push','*/2 * * * *',$job$
  select net.http_post(
    url:='https://gpdlrimrskohvgcanuod.supabase.co/functions/v1/miau-android-social-push',
    headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||decrypted_secret),
    body:='{}'::jsonb,timeout_milliseconds:=90000)
  from vault.decrypted_secrets
  where name='miauboxd_android_push_dispatch_token' and decrypted_secret ~ '^[a-f0-9]{64}$'
$job$);
select cron.alter_job(job_id:=jobid,active:=false) from cron.job where jobname='miauboxd-android-social-push';
commit;
