-- 51.4e: durable mention links and private moderation workflow.
begin;
create table miauboxd_private.mention_links (
 review_id uuid references public.miauboxd_social_reviews(id) on delete cascade,
 review_reply uuid references public.miauboxd_social_replies(id) on delete cascade,
 activity_reply uuid references public.miauboxd_social_activity_replies(id) on delete cascade,
 handle text not null check(char_length(handle) between 3 and 24),
 target uuid references public.miauboxd_social_profiles(user_id) on delete set null,
 check(num_nonnulls(review_id,review_reply,activity_reply)=1),
 unique nulls not distinct(review_id,review_reply,activity_reply,handle)
);
alter table miauboxd_private.mention_links enable row level security;
revoke all on miauboxd_private.mention_links from public,anon,authenticated;
grant select on miauboxd_private.mention_links to authenticated;
create policy mention_links_visible on miauboxd_private.mention_links for select to authenticated
using (
 (review_id is not null and exists(select 1 from public.miauboxd_social_reviews x where x.id=review_id)
 or review_reply is not null and exists(select 1 from public.miauboxd_social_replies x where x.id=review_reply)
 or activity_reply is not null and exists(select 1 from public.miauboxd_social_activity_replies x where x.id=activity_reply))
 and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=target)
);
create function miauboxd_private.bind_mentions()
returns trigger language plpgsql security definer set search_path=''
as $fn$
declare row_data jsonb:=to_jsonb(new); rr uuid; rc uuid; ac uuid; sender uuid;
 body_text text; handles text[]; h text; dest uuid;
begin
 if tg_table_name='miauboxd_social_reviews' then
   rr:=new.id; sender:=new.user_id; body_text:=new.review;
 elsif tg_table_name='miauboxd_social_replies' then
   rc:=new.id; sender:=new.author_id; body_text:=new.body;
 else
   ac:=new.id; sender:=new.author_id; body_text:=new.body;
 end if;
 if sender is distinct from auth.uid() then return new; end if;
 select coalesce(array_agg(q.h),array[]::text[]) into handles from (
   select distinct lower(m[1]) as h from regexp_matches(body_text,
   '(?<![a-zA-Z0-9_@.])@([a-zA-Z0-9_]{3,24})(?![a-zA-Z0-9_])','g') m order by 1 limit 10
 ) q;
 delete from miauboxd_private.mention_links l where
   l.review_id is not distinct from rr and l.review_reply is not distinct from rc
   and l.activity_reply is not distinct from ac and not(l.handle=any(handles));
 foreach h in array handles loop
   select p.user_id into dest from public.miauboxd_social_profiles p where p.username=h
     and not miauboxd_private.is_blocked(p.user_id)
     and (p.user_id=sender or p.discoverable or not p.is_private or exists(
       select 1 from public.miauboxd_social_follows f where
       (f.follower_id=sender and f.followed_id=p.user_id) or (f.followed_id=sender and f.follower_id=p.user_id)));
   insert into miauboxd_private.mention_links(review_id,review_reply,activity_reply,handle,target)
     values(rr,rc,ac,h,dest) on conflict do nothing;
 end loop;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.bind_mentions() from public,anon,authenticated;
create trigger miauboxd_bind_mentions after insert or update of review on public.miauboxd_social_reviews for each row execute function miauboxd_private.bind_mentions();
create trigger miauboxd_bind_mentions after insert or update of body on public.miauboxd_social_replies for each row execute function miauboxd_private.bind_mentions();
create trigger miauboxd_bind_mentions after insert or update of body on public.miauboxd_social_activity_replies for each row execute function miauboxd_private.bind_mentions();
create function public.miauboxd_social_resolve_mention(scope smallint,source_id uuid,mentioned_handle text)
returns uuid language sql stable security invoker set search_path=''
as $fn$
 select l.target from miauboxd_private.mention_links l
 where l.handle=lower(mentioned_handle) and
   (scope=0 and l.review_id=source_id or scope=1 and l.review_reply=source_id or scope=2 and l.activity_reply=source_id)
 limit 1;
$fn$;
revoke all on function public.miauboxd_social_resolve_mention(smallint,uuid,text) from public,anon,authenticated;
grant execute on function public.miauboxd_social_resolve_mention(smallint,uuid,text) to authenticated;

-- Reports are visible only to the reporter and database operators.
-- No client role can change status or moderate content.
create table public.miauboxd_social_reports (
 id uuid primary key default gen_random_uuid(),
 reporter uuid not null default auth.uid() references public.miauboxd_social_profiles(user_id) on delete cascade,
 scope smallint not null check(scope between 0 and 3),
 target uuid not null,
 reason smallint not null check(reason between 0 and 4),
 state smallint not null default 0 check(state between 0 and 2),
 created_at timestamptz not null default now(),
 unique(reporter,scope,target)
);
create index miauboxd_reports_queue on public.miauboxd_social_reports(state,created_at);
alter table public.miauboxd_social_reports enable row level security;
revoke all on public.miauboxd_social_reports from public,anon,authenticated;
grant select on public.miauboxd_social_reports to authenticated;
grant insert(scope,target,reason) on public.miauboxd_social_reports to authenticated;
create policy reports_own on public.miauboxd_social_reports for select to authenticated using(reporter=auth.uid());
create policy reports_submit on public.miauboxd_social_reports for insert to authenticated
with check(reporter=auth.uid() and (
 scope=0 and exists(select 1 from public.miauboxd_social_reviews x where x.id=target and x.user_id<>auth.uid())
 or scope=1 and exists(select 1 from public.miauboxd_social_replies x where x.id=target and x.author_id<>auth.uid())
 or scope=2 and exists(select 1 from public.miauboxd_social_activity_replies x where x.id=target and x.author_id<>auth.uid())
 or scope=3 and exists(select 1 from public.miauboxd_social_activity x where x.id=target and x.user_id<>auth.uid())
));
create function miauboxd_private.guard_report()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 if new.reporter is distinct from auth.uid() then raise exception 'Invalid actor' using errcode='42501'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.reporter::text,516));
 if exists(select 1 from public.miauboxd_social_reports r where r.reporter=new.reporter and r.scope=new.scope and r.target=new.target) then return new; end if;
 if (select count(*) from public.miauboxd_social_reports r where r.reporter=new.reporter and r.created_at>now()-interval '1 day')>=20
 or (select count(*) from public.miauboxd_social_reports r where r.reporter=new.reporter)>=500 then
   raise exception 'Report limit reached' using errcode='22023';
 end if;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.guard_report() from public,anon,authenticated;
create trigger miauboxd_guard_report before insert on public.miauboxd_social_reports for each row execute function miauboxd_private.guard_report();
create function public.miauboxd_social_report(content_scope smallint,content_id uuid,reason_code smallint)
returns void language sql security invoker set search_path=''
as $fn$
 insert into public.miauboxd_social_reports(scope,target,reason) values(content_scope,content_id,reason_code)
 on conflict(reporter,scope,target) do nothing;
$fn$;
revoke all on function public.miauboxd_social_report(smallint,uuid,smallint) from public,anon,authenticated;
grant execute on function public.miauboxd_social_report(smallint,uuid,smallint) to authenticated;

-- Restrictive policies preserve all previously defined privacy policies.
alter table public.miauboxd_social_reviews add column moderated boolean not null default false;
alter table public.miauboxd_social_replies add column moderated boolean not null default false;
alter table public.miauboxd_social_activity_replies add column moderated boolean not null default false;
alter table public.miauboxd_social_activity add column moderated boolean not null default false;
create policy reviews_not_moderated on public.miauboxd_social_reviews as restrictive for select to authenticated using(not moderated);
create policy replies_not_moderated on public.miauboxd_social_replies as restrictive for select to authenticated using(not moderated);
create policy activity_replies_not_moderated on public.miauboxd_social_activity_replies as restrictive for select to authenticated using(not moderated);
create policy activity_not_moderated on public.miauboxd_social_activity as restrictive for select to authenticated using(not moderated);
-- A review's suppression survives removal and later resynchronization.
create table miauboxd_private.moderated_reviews (
 user_id uuid references public.miauboxd_social_profiles(user_id) on delete cascade,
 kind smallint not null, catalog_id text not null, episode integer not null,
 primary key(user_id,kind,catalog_id,episode)
);
alter table miauboxd_private.moderated_reviews enable row level security;
revoke all on miauboxd_private.moderated_reviews from public,anon,authenticated;
create function miauboxd_private.retain_review_moderation()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 if exists(select 1 from miauboxd_private.moderated_reviews m where
   (m.user_id,m.kind,m.catalog_id,m.episode)=(new.user_id,new.kind,new.catalog_id,new.episode)) then new.moderated:=true; end if;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.retain_review_moderation() from public,anon,authenticated;
create trigger miauboxd_retain_review_moderation before insert on public.miauboxd_social_reviews for each row execute function miauboxd_private.retain_review_moderation();
-- Operator-only, invoked through SQL Editor; no client admin password/role.
create function miauboxd_private.resolve_report(report_id uuid,hide_content boolean)
returns void language plpgsql security invoker set search_path=''
as $fn$
declare report public.miauboxd_social_reports%rowtype;
begin
 if hide_content is null then raise exception 'Decision required'; end if;
 select * into report from public.miauboxd_social_reports where id=report_id and state=0 for update;
 if not found then raise exception 'Pending report not found'; end if;
 if hide_content then
   case report.scope
   when 0 then
     insert into miauboxd_private.moderated_reviews(user_id,kind,catalog_id,episode)
       select user_id,kind,catalog_id,episode from public.miauboxd_social_reviews where id=report.target on conflict do nothing;
     update public.miauboxd_social_reviews set moderated=true where id=report.target;
   when 1 then update public.miauboxd_social_replies set moderated=true where id=report.target;
   when 2 then update public.miauboxd_social_activity_replies set moderated=true where id=report.target;
   when 3 then update public.miauboxd_social_activity set moderated=true where id=report.target;
   end case;
 end if;
 update public.miauboxd_social_reports set state=case when hide_content then 1 else 2 end where id=report_id;
end;
$fn$;
revoke all on function miauboxd_private.resolve_report(uuid,boolean) from public,anon,authenticated;
create or replace function miauboxd_private.notify_social_interaction()
returns trigger language plpgsql security definer set search_path=''
as $fn$
declare row_data jsonb; root uuid; child uuid; sender uuid; dest uuid;
 is_activity boolean:=tg_table_name like '%activity%';
 is_like boolean:=tg_table_name like '%likes';
 rr uuid; ar uuid; rc uuid; ac uuid; body_text text; mention_handle text;
begin
 row_data:=case when tg_op='DELETE' then to_jsonb(old) else to_jsonb(new) end;
 root:=(row_data->>(case when is_activity then 'activity_id' else 'review_id' end))::uuid;
 if is_like then
   child:=(row_data->>'reply_id')::uuid;
   sender:=(row_data->>'actor_id')::uuid;
 else
   child:=(row_data->>'id')::uuid;
   sender:=(row_data->>'author_id')::uuid;
 end if;
 if is_activity then ar:=root; ac:=child; else rr:=root; rc:=child; end if;
 if tg_op='DELETE' then
   if is_like then
     delete from public.miauboxd_social_notifications n where n.actor=sender and n.kind=3
       and n.review_id is not distinct from rr and n.activity_id is not distinct from ar
       and n.review_reply is not distinct from rc and n.activity_reply is not distinct from ac;
   end if;
   return old;
 end if;
 if sender is distinct from auth.uid() then return new; end if;
 if is_like then
   if is_activity then
     if child is null then select user_id into dest from public.miauboxd_social_activity where id=root;
     else select author_id into dest from public.miauboxd_social_activity_replies where id=child; end if;
   else
     if child is null then select user_id into dest from public.miauboxd_social_reviews where id=root;
     else select author_id into dest from public.miauboxd_social_replies where id=child; end if;
   end if;
   perform miauboxd_private.emit_social_notice(dest,sender,3::smallint,rr,ar,rc,ac);
 else
   dest:=(row_data->>'reply_to')::uuid;
   if tg_op='INSERT' then
     perform miauboxd_private.emit_social_notice(dest,sender,4::smallint,rr,ar,rc,ac);
   end if;
   body_text:=row_data->>'body';
   -- Mention lookup at publication time fixes recipient identity despite rename.
   for mention_handle in select distinct lower(m[1]) from regexp_matches(body_text,
     '(?<![a-zA-Z0-9_@.])@([a-zA-Z0-9_]{3,24})(?![a-zA-Z0-9_])','g') m limit 10
   loop
     select l.target into dest from miauboxd_private.mention_links l
       where l.review_reply is not distinct from rc and l.activity_reply is not distinct from ac
         and l.review_id is null and l.handle=mention_handle;
     if dest is distinct from (row_data->>'reply_to')::uuid then
       perform miauboxd_private.emit_social_notice(dest,sender,5::smallint,rr,ar,rc,ac);
     end if;
   end loop;
 end if;
 return new;
end;
$fn$;

create or replace function miauboxd_private.notify_review_mentions()
returns trigger language plpgsql security definer set search_path=''
as $fn$
declare mention_handle text; dest uuid;
begin
 if new.user_id is distinct from auth.uid() or new.review='' then return new; end if;
 for mention_handle in select distinct lower(m[1]) from regexp_matches(new.review,
   '(?<![a-zA-Z0-9_@.])@([a-zA-Z0-9_]{3,24})(?![a-zA-Z0-9_])','g') m limit 10
 loop
   select l.target into dest from miauboxd_private.mention_links l where l.review_id=new.id and l.handle=mention_handle;
   perform miauboxd_private.emit_social_notice(dest,new.user_id,5::smallint,new.id,null,null,null);
 end loop;
 return new;
end;
$fn$;

create or replace function miauboxd_private.rotate_activity_id()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 if old.happened_at is distinct from new.happened_at or old.episode is distinct from new.episode then
   if auth.uid() is distinct from new.user_id then raise exception 'Invalid actor' using errcode='42501'; end if;
   delete from public.miauboxd_social_activity_likes where activity_id=old.id;
   delete from public.miauboxd_social_activity_replies where activity_id=old.id;
   new.id:=gen_random_uuid();
   new.moderated:=false;
 end if;
 return new;
end;
$fn$;
commit;
