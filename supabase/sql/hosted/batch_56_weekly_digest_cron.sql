-- Separate internal digest scheduler; independent of Android push.
begin;
select cron.schedule('miauboxd-weekly-digest','5 * * * *',$job$
 select public.miauboxd_weekly_digest_collect();
$job$);
select cron.alter_job(job_id:=jobid,active:=false) from cron.job where jobname='miauboxd-weekly-digest';
commit;
