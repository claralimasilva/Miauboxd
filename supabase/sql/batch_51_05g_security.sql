-- 51.5g: retain profile moderation for the lifetime of the account, not the profile.
begin;
create table miauboxd_private.moderated_accounts (
 user_id uuid primary key references auth.users(id) on delete cascade
);
alter table miauboxd_private.moderated_accounts enable row level security;
revoke all on miauboxd_private.moderated_accounts from public,anon,authenticated;
create policy moderated_accounts_no_direct_access on miauboxd_private.moderated_accounts
 for all to authenticated using(false) with check(false);
insert into miauboxd_private.moderated_accounts(user_id)
 select user_id from public.miauboxd_social_profiles where moderated on conflict do nothing;
create function miauboxd_private.retain_profile_moderation()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 if new.user_id is distinct from auth.uid() then raise exception 'Invalid actor' using errcode='42501'; end if;
 if exists(select 1 from miauboxd_private.moderated_accounts m where m.user_id=new.user_id) then
   new.moderated:=true;
 end if;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.retain_profile_moderation() from public,anon,authenticated;
create trigger miauboxd_retain_profile_moderation before insert on public.miauboxd_social_profiles
 for each row execute function miauboxd_private.retain_profile_moderation();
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
   when 4 then
     insert into miauboxd_private.moderated_accounts(user_id)
       select id from auth.users where id=report.target on conflict do nothing;
     update public.miauboxd_social_profiles set moderated=true where user_id=report.target;
   end case;
 end if;
 update public.miauboxd_social_reports set state=case when hide_content then 1 else 2 end where id=report_id;
end;
$fn$;


create or replace function miauboxd_private.connection_counts(target uuid)
returns table(followers bigint, following bigint)
language sql stable security definer set search_path = ''
as $fn$
  select
    (select count(*) from public.miauboxd_social_follows f
     where f.followed_id=target and f.accepted
       and not miauboxd_private.is_blocked(f.follower_id)
       and exists(select 1 from public.miauboxd_social_profiles peer where peer.user_id=f.follower_id and not peer.moderated)),
    (select count(*) from public.miauboxd_social_follows f
     where f.follower_id=target and f.accepted
       and not miauboxd_private.is_blocked(f.followed_id)
       and exists(select 1 from public.miauboxd_social_profiles peer where peer.user_id=f.followed_id and not peer.moderated))
  where auth.uid() is not null and not miauboxd_private.is_blocked(target)
    and exists(select 1 from public.miauboxd_social_profiles p
      where p.user_id=target and not p.moderated and (p.user_id=auth.uid() or not p.is_private
        or exists(select 1 from public.miauboxd_social_follows f
          where f.follower_id=auth.uid() and f.followed_id=target and f.accepted)));
$fn$;

create or replace function miauboxd_private.sync_reviews_latest(
  expected uuid, request_id uuid, modified_at timestamptz, works jsonb,
  progress_rows jsonb, reviews jsonb
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare actor uuid:=auth.uid(); result jsonb; previous uuid;
begin
  if actor is null then raise exception 'Invalid actor' using errcode='42501'; end if;
  if jsonb_typeof(reviews) is distinct from 'array' or jsonb_array_length(reviews)>10000
    or octet_length(reviews::text)>2000000 then
    raise exception 'Invalid reviews' using errcode='22023'; end if;
  perform 1 from public.miauboxd_social_profiles p
    where p.user_id=actor and p.share_library and not p.moderated for no key update;
  if not found then raise exception 'Sharing disabled' using errcode='42501'; end if;
  select source_revision into previous from miauboxd_private.library_revision where user_id=actor;
  result:=miauboxd_private.sync_library_latest(expected,request_id,modified_at,works,progress_rows);
  if (result->>'applied')::boolean is distinct from true or previous=request_id then return result; end if;

  delete from public.miauboxd_social_reviews r where r.user_id=actor and
    (not miauboxd_private.can_share_work(actor,r.work_key,'reviews') or
     not exists(select 1 from jsonb_to_recordset(reviews) x(kind smallint,catalog_id text,episode integer)
       where (x.kind,x.catalog_id,x.episode)=(r.kind,r.catalog_id,r.episode)));
  insert into public.miauboxd_social_reviews(user_id,work_key,kind,catalog_id,episode,rating,review,emotion)
    select actor,x.work_key,x.kind,x.catalog_id,x.episode,x.rating,x.review,x.emotion
    from jsonb_to_recordset(reviews) x(work_key text,kind smallint,catalog_id text,episode integer,rating smallint,review text,emotion smallint)
    join public.miauboxd_social_works w on w.user_id=actor and w.work_key=x.work_key
      and w.kind=x.kind and w.catalog_id=x.catalog_id
    where miauboxd_private.can_share_work(actor,x.work_key,'reviews')
    on conflict(user_id,kind,catalog_id,episode) do update set
      work_key=excluded.work_key,rating=excluded.rating,review=excluded.review,emotion=excluded.emotion
    where (miauboxd_social_reviews.work_key,miauboxd_social_reviews.rating,miauboxd_social_reviews.review,miauboxd_social_reviews.emotion)
       is distinct from (excluded.work_key,excluded.rating,excluded.review,excluded.emotion);
  return result;
end;
$fn$;

commit;
