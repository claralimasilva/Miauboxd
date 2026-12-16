-- Hosted Supabase only; execute as postgres after 51.5a.
create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;
select cron.schedule('miauboxd-social-retention-daily','15 7 * * *','select miauboxd_private.clean_social_expired(1000);');
