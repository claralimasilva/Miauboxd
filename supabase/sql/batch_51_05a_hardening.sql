-- 51.5a: bounded social writes, cascade indexes and maintenance.
begin;
-- Keep existing permissions, cache the caller's UID in statement initplans.
do $m$
declare p record; q text; c text;
begin
 for p in select schemaname,tablename,policyname,qual,with_check from pg_policies
   where schemaname='public' and tablename like 'miauboxd_social_%'
 loop
   -- Existing scalar subqueries are already optimized.
   q:=regexp_replace(p.qual,'(?<!SELECT )auth\.uid\(\)','(select auth.uid())','gi');
   c:=regexp_replace(p.with_check,'(?<!SELECT )auth\.uid\(\)','(select auth.uid())','gi');
   if q is distinct from p.qual or c is distinct from p.with_check then
     execute format('alter policy %I on %I.%I%s%s',p.policyname,p.schemaname,p.tablename,
       case when q is not null then ' using ('||q||')' else '' end,
       case when c is not null then ' with check ('||c||')' else '' end);
   end if;
 end loop;
end;
$m$;

-- Cover foreign keys used by cascades, profile deletion, and mention resolution.
create index miauboxd_mentions_review_reply on miauboxd_private.mention_links(review_reply,handle);
create index miauboxd_mentions_activity_reply on miauboxd_private.mention_links(activity_reply,handle);
create index miauboxd_mentions_target on miauboxd_private.mention_links(target);
create index miauboxd_review_likes_reply_fk on public.miauboxd_social_review_likes(review_id,reply_id);
create index miauboxd_activity_likes_reply_fk on public.miauboxd_social_activity_likes(activity_id,reply_id);
create index miauboxd_replies_recipient on public.miauboxd_social_replies(reply_to);
create index miauboxd_activity_replies_recipient on public.miauboxd_social_activity_replies(reply_to);
create index miauboxd_notices_actor on public.miauboxd_social_notifications(actor);
create index miauboxd_notices_review on public.miauboxd_social_notifications(review_id);
create index miauboxd_notices_activity on public.miauboxd_social_notifications(activity_id);
create index miauboxd_notices_review_reply on public.miauboxd_social_notifications(review_reply);
create index miauboxd_notices_activity_reply on public.miauboxd_social_notifications(activity_reply);
create index miauboxd_notices_expiry on public.miauboxd_social_notifications(created_at);

-- One row per actor/category; retries that do not insert a row cost nothing.
-- Deleting a comment or like does not reset the rate counter.
create table miauboxd_private.write_budget (
 actor uuid not null references public.miauboxd_social_profiles(user_id) on delete cascade,
 bucket smallint not null check(bucket between 0 and 2),
 window_start timestamptz not null,
 used integer not null check(used between 1 and 120),
 primary key(actor,bucket)
);
alter table miauboxd_private.write_budget enable row level security;
revoke all on miauboxd_private.write_budget from public,anon,authenticated;
create policy write_budget_no_direct_access on miauboxd_private.write_budget for all to authenticated using(false) with check(false);

create function miauboxd_private.limit_social_write()
returns trigger language plpgsql security definer set search_path=''
as $fn$
declare caller uuid:=auth.uid(); bucket_id smallint; cap integer; row_limit integer; total bigint; count_used integer;
 start_at timestamptz;
begin
 if caller is null then raise exception 'Invalid actor' using errcode='42501'; end if;
 if tg_table_name like '%likes' then
   if new.actor_id is distinct from caller then raise exception 'Invalid actor' using errcode='42501'; end if;
   bucket_id:=0; cap:=120; row_limit:=5000;
 elsif tg_table_name like '%replies' then
   if new.author_id is distinct from caller then raise exception 'Invalid actor' using errcode='42501'; end if;
   if tg_op='UPDATE' then
     if old.body is not distinct from new.body then return new; end if;
   end if;
   bucket_id:=1; cap:=30; row_limit:=1000;
 else
   if new.reporter is distinct from caller then raise exception 'Invalid actor' using errcode='42501'; end if;
   bucket_id:=2; cap:=20; row_limit:=500;
 end if;
 start_at:=date_trunc(case when bucket_id=2 then 'day' else 'hour' end,now(),'UTC');
 insert into miauboxd_private.write_budget as b(actor,bucket,window_start,used)
 values(caller,bucket_id,start_at,1)
 on conflict on constraint write_budget_pkey do update set
 window_start=excluded.window_start,used=case when b.window_start=excluded.window_start then b.used+1 else 1 end
 where b.window_start<>excluded.window_start or b.used<cap
 returning used into count_used;
 if count_used is null then raise exception 'Social write rate limit reached' using errcode='22023'; end if;
 if tg_op='INSERT' then
   if bucket_id=0 then
     select (select count(*) from public.miauboxd_social_review_likes l where l.actor_id=caller)
       +(select count(*) from public.miauboxd_social_activity_likes l where l.actor_id=caller) into total;
   elsif bucket_id=1 then
     select (select count(*) from public.miauboxd_social_replies x where x.author_id=caller)
       +(select count(*) from public.miauboxd_social_activity_replies x where x.author_id=caller) into total;
   else
     select count(*) into total from public.miauboxd_social_reports x where x.reporter=caller;
   end if;
   if total>row_limit then raise exception 'Social storage limit reached' using errcode='22023'; end if;
 end if;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.limit_social_write() from public,anon,authenticated;
create trigger miauboxd_budget_review_like after insert on public.miauboxd_social_review_likes for each row execute function miauboxd_private.limit_social_write();
create trigger miauboxd_budget_activity_like after insert on public.miauboxd_social_activity_likes for each row execute function miauboxd_private.limit_social_write();
create trigger miauboxd_budget_review_reply after insert or update of body on public.miauboxd_social_replies for each row execute function miauboxd_private.limit_social_write();
create trigger miauboxd_budget_activity_reply after insert or update of body on public.miauboxd_social_activity_replies for each row execute function miauboxd_private.limit_social_write();
create trigger miauboxd_budget_report after insert on public.miauboxd_social_reports for each row execute function miauboxd_private.limit_social_write();

-- Operator-only maintenance in bounded batches. Never touches local backups,
-- current reviews, unresolved reports or suppression records.
create function miauboxd_private.clean_social_expired(batch_size integer default 1000)
returns jsonb language plpgsql security invoker set search_path=''
as $fn$
declare notices integer; events integer; reports integer; budgets integer;
begin
 if batch_size is null or batch_size not between 1 and 5000 then raise exception 'Invalid batch size' using errcode='22023'; end if;
 delete from public.miauboxd_social_notifications n where n.id in (
   select x.id from public.miauboxd_social_notifications x where x.created_at<=now()-interval '30 days'
   order by x.created_at limit batch_size for update skip locked);
 get diagnostics notices=row_count;
 delete from public.miauboxd_social_activity a where a.id in (
   select x.id from public.miauboxd_social_activity x where x.happened_at<=now()-interval '30 days'
   order by x.happened_at limit batch_size for update skip locked);
 get diagnostics events=row_count;
 delete from public.miauboxd_social_reports r where r.id in (
   select x.id from public.miauboxd_social_reports x where x.state<>0 and x.created_at<=now()-interval '90 days'
   order by x.created_at limit batch_size for update skip locked);
 get diagnostics reports=row_count;
 delete from miauboxd_private.write_budget b where (b.actor,b.bucket) in (
   select x.actor,x.bucket from miauboxd_private.write_budget x where x.window_start<=now()-interval '2 days'
   order by x.window_start limit batch_size for update skip locked);
 get diagnostics budgets=row_count;
 return jsonb_build_object('notifications',notices,'activities',events,'resolved_reports',reports,'budgets',budgets);
end;
$fn$;
revoke all on function miauboxd_private.clean_social_expired(integer) from public,anon,authenticated;
-- Explicit denial documents the intentionally inaccessible tables.
create policy revision_no_direct_access on miauboxd_private.library_revision for all to authenticated using(false) with check(false);
create policy moderated_no_direct_access on miauboxd_private.moderated_reviews for all to authenticated using(false) with check(false);
commit;
