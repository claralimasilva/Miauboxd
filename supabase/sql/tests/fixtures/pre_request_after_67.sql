CREATE OR REPLACE FUNCTION miau_oauth_private.pre_request()
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  route text := current_setting('request.path', true);
begin
  if auth.jwt()->>'client_id' is null then return; end if;
  if coalesce(route, '') = '/miaugic_victory_backups' and miau_oauth_private.app_allowed('miaugic') then
    return;
  end if;
  -- Miauyomi OAuth: release 2.0.1 library requests only; table RLS still applies.
  if ((route = '/miauyomi_library_sync' and current_setting('request.method', true) = 'GET')
      or (route = '/rpc/miauyomi_save_library' and current_setting('request.method', true) = 'POST'))
     and miau_oauth_private.app_allowed('miauyomi') then
    return;
  end if;
  -- Exact routes used by Miau Treino; ownership/membership checks remain in place.
  if miau_oauth_private.app_allowed('miau-treino') and
      coalesce(route, '') in (
        '/rpc/gymiau_list_notices',
        '/rpc/gymiau_set_android_push',
        '/rpc/gymiau_read_notice',
        '/rpc/gymiau_post_interaction',
        '/miau_backups',
        '/rpc/gymiau_action',
        '/rpc/gymiau_group_view',
        '/rpc/gymiau_group_ranking',
        '/rpc/gymiau_post_action',
        '/rpc/gymiau_group_feed',
        '/rpc/gymiau_moderate_post',
        '/rpc/gymiau_banner_action',
        '/rpc/gymiau_fitness_action'
      ) then
    return;
  end if;

  -- MIAUBOXD_FRIEND_ACTIVITY_OAUTH_SCOPE_V1
  if (
    (route = '/miauboxd_android_push_devices' and current_setting('request.method', true) in ('POST','DELETE'))
    or (current_setting('request.method', true) = 'POST' and route in (
      '/rpc/miauboxd_friendship_status',
      '/rpc/miauboxd_friendship_change',
      '/rpc/miauboxd_my_friends',
      '/rpc/miauboxd_friendship_inbox',
      '/rpc/miauboxd_friend_feed_v1',
      '/rpc/miauboxd_social_feed_v2',
      -- MIAUBOXD_JUNTOS_OAUTH_SCOPE_V1
      '/rpc/miauboxd_friends_work_list',
      '/rpc/miauboxd_friends_work_invited',
      '/rpc/miauboxd_friends_work_invite',
      '/rpc/miauboxd_friends_work_respond',
      '/rpc/miauboxd_friends_work_progress',
      '/rpc/miauboxd_friends_work_auto_progress'
    ))
  ) and miau_oauth_private.app_allowed('miauboxd') then
    return;
  end if;
  if not miau_oauth_private.app_allowed('miauboxd') or
      coalesce(route, '') not in (
        '/miau_backups', '/rpc/miauboxd_books_backup_fetch', '/rpc/miauboxd_books_backup_upload',
        '/miauboxd_credential_backups',
        '/miauboxd_social_activity',
        '/miauboxd_social_activity_likes',
        '/miauboxd_social_activity_replies',
        '/miauboxd_social_blocks',
        '/miauboxd_social_follows',
        '/miauboxd_social_hidden_works',
        '/miauboxd_social_notifications',
        '/miauboxd_social_profiles',
        '/miauboxd_social_progress',
        '/miauboxd_social_replies',
        '/miauboxd_social_reports',
        '/miauboxd_social_review_likes',
        '/miauboxd_social_reviews',
        '/miauboxd_social_works', '/miauboxd_price_watches', '/miauboxd_price_notices',
        '/rpc/miau_backup_revision',
        '/rpc/miauboxd_social_activity_reactions',
        '/rpc/miauboxd_social_counts',
        '/rpc/miauboxd_social_library_summary',
        '/rpc/miauboxd_social_mark_notices_read',
        '/rpc/miauboxd_social_report',
        '/rpc/miauboxd_social_resolve_mention',
        '/rpc/miauboxd_social_review_reactions',
        '/rpc/miauboxd_social_review_summary', '/rpc/miauboxd_social_review_interaction_summary', '/rpc/miauboxd_social_review_interaction_summary_v2', '/miauboxd_community_posts', '/miauboxd_community_likes', '/miauboxd_community_replies', '/miauboxd_community_spoiler_flags', '/rpc/miauboxd_community_interaction_summary', '/rpc/miauboxd_community_reply_reactions', '/rpc/miauboxd_community_set_reply_like', '/rpc/miauboxd_inbox_status', '/rpc/miauboxd_weekly_digest_preference', '/rpc/miauboxd_weekly_digest_read',
        '/rpc/miauboxd_social_revision',
        '/rpc/miauboxd_social_send_activity_reply',
        '/rpc/miauboxd_social_send_review_reply',
        '/rpc/miauboxd_social_set_activity_like',
        '/rpc/miauboxd_social_set_review_like',
        '/rpc/miauboxd_social_sync_v5',
        '/rpc/miauboxd_social_withdraw_reviews', '/miauboxd_award_votes', '/rpc/miauboxd_award_cast_vote', '/rpc/miauboxd_award_suggest'
      ) then
    raise insufficient_privilege using message = 'OAuth app access not allowed';
  end if;
end
$function$
