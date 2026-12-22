-- Draft: execute only after deploying a dedicated private storage/cleanup integration.
begin;
create table miauboxd_private.social_media_limits (
 actor uuid not null, operation text not null, window_start timestamptz not null,
 hits integer not null, primary key(actor,operation)
);
revoke all on miauboxd_private.social_media_limits from public,anon,authenticated;
grant select,insert,update on miauboxd_private.social_media_limits to service_role;
create table public.miauboxd_social_attachments (
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null,
 post_id uuid,
 review_kind smallint,
 review_catalog text,
 review_episode integer,
 mime text not null check(mime in ('image/jpeg','image/png','image/webp','image/gif')),
 state text not null default 'reserved' check(state in ('reserved','ready','cleanup')),
 version text check(length(version) between 1 and 1024 and version <> 'null'),
 giphy_id text check(giphy_id is null or giphy_id ~ '^[A-Za-z0-9]{1,64}$'),
 checked_at timestamptz,
 created_at timestamptz not null default now(),
 check((post_id is not null and review_kind is null and review_catalog is null and review_episode is null)
   or (post_id is null and review_kind is not null and review_kind between 0 and 4
     and review_catalog is not null and length(review_catalog) between 1 and 80
     and review_episode is not null and review_episode between 0 and 100000)),
 check(state <> 'ready' or (version is not null) <> (giphy_id is not null)),
 check(giphy_id is null or (mime='image/gif' and version is null and state<>'reserved'))
);
create unique index miauboxd_social_attachments_post_one on public.miauboxd_social_attachments(post_id)
 where state <> 'cleanup' and post_id is not null;
create unique index miauboxd_social_attachments_review_one
 on public.miauboxd_social_attachments(owner_id,review_kind,review_catalog,review_episode)
 where state <> 'cleanup' and post_id is null;
create index miauboxd_social_attachments_owner on public.miauboxd_social_attachments(owner_id,created_at);
alter table public.miauboxd_social_attachments enable row level security;
revoke all on public.miauboxd_social_attachments from public,anon,authenticated,service_role;
-- No storage locator or provider URL is exposed; only an opaque GIPHY ID.
grant select(id,owner_id,post_id,review_kind,review_catalog,review_episode,mime,giphy_id)
 on public.miauboxd_social_attachments to authenticated;
grant select on public.miauboxd_social_attachments to service_role;
create policy social_attachment_read on public.miauboxd_social_attachments
 for select to authenticated using (
   state = 'ready' and (
     (post_id is not null and exists(select 1 from public.miauboxd_community_posts p
       where p.id=post_id and p.author_id=owner_id and not p.moderated))
     or
     (post_id is null and exists(select 1 from public.miauboxd_social_reviews r
       where (r.user_id,r.kind,r.catalog_id,r.episode)=(owner_id,review_kind,review_catalog,review_episode)))
   )
 );

-- Lock exact parent during reservation/finalization. Parent DELETE trigger uses same
-- parent->attachment order. Review rows only exist for the authorized social projection.
create function miauboxd_private.social_attachment_owner_lock(
 actor uuid, p_id uuid, r_kind smallint, r_catalog text, r_episode integer
) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if p_id is not null then
   if r_kind is not null or r_catalog is not null or r_episode is not null then return false; end if;
   perform 1 from public.miauboxd_community_posts p where p.id=p_id and p.author_id=actor
     and not p.moderated for update;
 else
   perform 1 from public.miauboxd_social_reviews r where (r.user_id,r.kind,r.catalog_id,r.episode)
     =(actor,r_kind,r_catalog,r_episode) for update;
 end if;
 return found;
end;
$$;
revoke all on function miauboxd_private.social_attachment_owner_lock(uuid,uuid,smallint,text,integer)
 from public,anon,authenticated,service_role;

-- service_role only: actor must come from verified JWT, not request body.
create function public.miauboxd_social_attachment_reserve(
 actor uuid,p_id uuid,r_kind smallint,r_catalog text,r_episode integer,media_type text
) returns uuid language plpgsql security definer set search_path='' as $$
declare reserved uuid;
begin
 if actor is null or not miauboxd_private.social_attachment_owner_lock(actor,p_id,r_kind,r_catalog,r_episode)
 then return null; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('miauboxd-social-media:'||actor::text,0));
 if (select count(*) from public.miauboxd_social_attachments a where owner_id=actor
       and (state <> 'cleanup' or created_at>now()-interval '1 hour')) >= 50
    or (select count(*) from public.miauboxd_social_attachments a where owner_id=actor
       and created_at>now()-interval '1 hour') >= 12 then return null; end if;
 insert into public.miauboxd_social_attachments(owner_id,post_id,review_kind,review_catalog,review_episode,mime)
 values(actor,p_id,r_kind,r_catalog,r_episode,media_type)
 on conflict do nothing returning id into reserved;
 return reserved;
end;
$$;
create function public.miauboxd_social_attachment_finish(actor uuid, attachment uuid, stored_version text)
returns boolean language plpgsql security definer set search_path='' as $$
declare a public.miauboxd_social_attachments%rowtype;
begin
 if stored_version is null or stored_version='null' or length(stored_version) not between 1 and 1024
 then return false; end if;
 select * into a from public.miauboxd_social_attachments where id=attachment and owner_id=actor;
 if not found or a.state <> 'reserved' or not miauboxd_private.social_attachment_owner_lock(
 actor,a.post_id,a.review_kind,a.review_catalog,a.review_episode) then return false; end if;
 update public.miauboxd_social_attachments set version=stored_version,state='ready'
 where id=attachment and owner_id=actor and state='reserved' and created_at>now()-interval '10 minutes';
 return found;
end;
$$;
-- The GIPHY client keeps the provider ID only. This path never writes S3 bytes.
create function public.miauboxd_social_attachment_link_giphy(
 actor uuid,p_id uuid,r_kind smallint,r_catalog text,r_episode integer,provider_id text
) returns uuid language plpgsql security definer set search_path='' as $$
declare reserved uuid;
begin
 if provider_id is null or provider_id !~ '^[A-Za-z0-9]{1,64}$' then return null; end if;
 reserved := public.miauboxd_social_attachment_reserve(actor,p_id,r_kind,r_catalog,r_episode,'image/gif');
 if reserved is null then return null; end if;
 update public.miauboxd_social_attachments set giphy_id=provider_id,state='ready'
 where id=reserved and owner_id=actor and state='reserved';
 if not found then raise exception 'Could not finalize GIF reference'; end if;
 return reserved;
end;
$$;

-- The worker keeps cleanup rows as durable tombstones until the exact returned object
-- version is gone and any in-flight write is accounted for. No direct DELETE grant.
create function public.miauboxd_social_attachment_retire(
 actor uuid, attachment uuid, stored_version text default null, allow_ready boolean default false
) returns boolean language plpgsql security definer set search_path='' as $$
begin
 update public.miauboxd_social_attachments set state='cleanup',version=coalesce(version,stored_version)
 where id=attachment and owner_id=actor and (state<>'ready' or allow_ready)
   and (giphy_id is null or stored_version is null)
   and (stored_version is null or version is null or version=stored_version);
 return found;
end;
$$;
revoke all on function public.miauboxd_social_attachment_reserve(uuid,uuid,smallint,text,integer,text),
 public.miauboxd_social_attachment_finish(uuid,uuid,text),
 public.miauboxd_social_attachment_link_giphy(uuid,uuid,smallint,text,integer,text),
 public.miauboxd_social_attachment_retire(uuid,uuid,text,boolean) from public,anon,authenticated;
grant execute on function public.miauboxd_social_attachment_reserve(uuid,uuid,smallint,text,integer,text),
 public.miauboxd_social_attachment_finish(uuid,uuid,text),
 public.miauboxd_social_attachment_link_giphy(uuid,uuid,smallint,text,integer,text),
 public.miauboxd_social_attachment_retire(uuid,uuid,text,boolean) to service_role;

create function miauboxd_private.social_attachment_parent_deleted()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='miauboxd_community_posts' then
  update public.miauboxd_social_attachments set state='cleanup'
   where post_id=old.id and owner_id=old.author_id and state<>'cleanup';
 else
  update public.miauboxd_social_attachments set state='cleanup'
   where post_id is null and (owner_id,review_kind,review_catalog,review_episode)
      =(old.user_id,old.kind,old.catalog_id,old.episode) and state<>'cleanup';
 end if;
 return old;
end;
$$;
revoke all on function miauboxd_private.social_attachment_parent_deleted() from public,anon,authenticated,service_role;
create trigger miauboxd_attachment_remove_post after delete on public.miauboxd_community_posts
 for each row execute function miauboxd_private.social_attachment_parent_deleted();
create trigger miauboxd_attachment_remove_review after delete on public.miauboxd_social_reviews
 for each row execute function miauboxd_private.social_attachment_parent_deleted();
commit;
