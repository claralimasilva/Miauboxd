-- Candidate only. Apply after batch 64, review and isolated tests; no credentials.
begin;
create role miauboxd_media_gateway nologin noinherit nobypassrls;
create role miauboxd_media_cleanup nologin noinherit nobypassrls;
grant authenticated to miauboxd_media_gateway;
grant usage on schema miauboxd_private to miauboxd_media_gateway;
grant select, insert, update on miauboxd_private.social_media_limits to miauboxd_media_gateway;
grant select on public.miauboxd_social_attachments to miauboxd_media_gateway;
create policy social_attachment_gateway_lookup on public.miauboxd_social_attachments for select to miauboxd_media_gateway using (true);
grant execute on function public.miauboxd_social_attachment_reserve(uuid,uuid,smallint,text,integer,text),
 public.miauboxd_social_attachment_finish(uuid,uuid,text),
 public.miauboxd_social_attachment_retire(uuid,uuid,text,boolean) to miauboxd_media_gateway;
grant select(id,version,giphy_id,state,created_at,checked_at), update(state,checked_at), delete on public.miauboxd_social_attachments to miauboxd_media_cleanup;
create policy media_cleanup_read on public.miauboxd_social_attachments for select to miauboxd_media_cleanup
 using (state='cleanup' or (state='reserved' and created_at<now()-interval '10 minutes'));
create policy media_cleanup_update on public.miauboxd_social_attachments for update to miauboxd_media_cleanup
 using (state='cleanup' or (state='reserved' and created_at<now()-interval '10 minutes')) with check(state='cleanup');
create policy media_cleanup_delete on public.miauboxd_social_attachments for delete to miauboxd_media_cleanup
 using(state='cleanup' and created_at<now()-interval '1 hour');
commit;
