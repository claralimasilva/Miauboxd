-- 51.5d: immediate privacy withdrawal and profile reporting.
begin;
alter table public.miauboxd_social_reports drop constraint miauboxd_social_reports_scope_check;
alter table public.miauboxd_social_reports add constraint miauboxd_social_reports_scope_check check(scope between 0 and 4);
alter policy reports_submit on public.miauboxd_social_reports
with check(reporter=auth.uid() and (
 scope=0 and exists(select 1 from public.miauboxd_social_reviews x where x.id=target and x.user_id<>auth.uid())
 or scope=1 and exists(select 1 from public.miauboxd_social_replies x where x.id=target and x.author_id<>auth.uid())
 or scope=2 and exists(select 1 from public.miauboxd_social_activity_replies x where x.id=target and x.author_id<>auth.uid())
 or scope=3 and exists(select 1 from public.miauboxd_social_activity x where x.id=target and x.user_id<>auth.uid())
 or scope=4 and exists(select 1 from public.miauboxd_social_profiles x where x.user_id=target and x.user_id<>auth.uid())
));

alter table public.miauboxd_social_profiles add column moderated boolean not null default false;
-- Owner retains account management; other viewers cannot see moderated profiles.
create policy profiles_not_moderated on public.miauboxd_social_profiles as restrictive for select to authenticated
using(not moderated or user_id=(select auth.uid()));
create or replace function miauboxd_private.can_share_work(
  owner_id uuid, instance_key text, scope text
)
returns boolean language sql stable security definer
set search_path = ''
as $$
  select auth.uid() is not null
    and instance_key ~ '^[0-9a-f]{64}$'
    and not miauboxd_private.is_blocked(owner_id)
    and exists (
      select 1 from public.miauboxd_social_profiles p
      where p.user_id = owner_id
        and not p.moderated
        and p.share_library
        and case scope
          when 'library' then true
          when 'progress' then p.share_progress
          when 'reviews' then p.share_reviews
          when 'activity' then p.share_activity
          else false
        end
        and (
          not p.is_private or p.user_id = auth.uid()
          or exists (
            select 1 from public.miauboxd_social_follows f
            where f.follower_id = auth.uid()
              and f.followed_id = p.user_id and f.accepted
          )
        )
        and not exists (
          select 1 from public.miauboxd_social_hidden_works h
          where h.user_id = p.user_id and h.work_key = instance_key
        )
    );
$$;

create or replace function miauboxd_private.resolve_report(report_id uuid,hide_content boolean)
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
   when 4 then update public.miauboxd_social_profiles set moderated=true where user_id=report.target;
   end case;
 end if;
 update public.miauboxd_social_reports set state=case when hide_content then 1 else 2 end where id=report_id;
end;
$fn$;

-- Withdraw only caller-owned rows, under the same lock as snapshot publication.
-- A privacy change advances the modification floor; older snapshots cannot restore it.
create function miauboxd_private.withdraw_reviews(keys jsonb,changed_at timestamptz)
returns boolean language plpgsql security definer set search_path=''
as $fn$
declare caller uuid:=auth.uid(); previous miauboxd_private.library_revision%rowtype; removed integer;
begin
 if caller is null then raise exception 'Invalid actor' using errcode='42501'; end if;
 if changed_at is null or changed_at<'1970-01-01'::timestamptz or changed_at>now()+interval '5 minutes'
   or jsonb_typeof(keys) is distinct from 'array' or jsonb_array_length(keys)>10000 or octet_length(keys::text)>1000000 then
   raise exception 'Invalid withdrawal' using errcode='22023'; end if;
 perform 1 from public.miauboxd_social_profiles p where p.user_id=caller for no key update;
 if not found then return true; end if;
 select * into previous from miauboxd_private.library_revision r where r.user_id=caller;
 if not found then return true; end if;
 if changed_at<previous.source_modified_at then return false; end if;
 delete from public.miauboxd_social_reviews r where r.user_id=caller
 and exists(select 1 from jsonb_to_recordset(keys) k(kind smallint,catalog_id text,episode integer)
 where (k.kind,k.catalog_id,k.episode)=(r.kind,r.catalog_id,r.episode));
 get diagnostics removed=row_count;
 if removed>0 then
   update miauboxd_private.library_revision r set source_modified_at=greatest(r.source_modified_at,changed_at),
     revision=gen_random_uuid() where r.user_id=caller;
 end if;
 return true;
end;
$fn$;
revoke all on function miauboxd_private.withdraw_reviews(jsonb,timestamptz) from public,anon,authenticated;
grant execute on function miauboxd_private.withdraw_reviews(jsonb,timestamptz) to authenticated;
create function public.miauboxd_social_withdraw_reviews(keys jsonb,changed_at timestamptz)
returns boolean language sql security invoker set search_path=''
as $fn$ select miauboxd_private.withdraw_reviews(keys,changed_at); $fn$;
revoke all on function public.miauboxd_social_withdraw_reviews(jsonb,timestamptz) from public,anon,authenticated;
grant execute on function public.miauboxd_social_withdraw_reviews(jsonb,timestamptz) to authenticated;
commit;
