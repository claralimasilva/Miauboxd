-- Books append kind 4; existing discriminator values and RLS are unchanged.
-- Episode constraints still permit episode > 0 only for series and anime.
begin;
set local lock_timeout = '5s';

alter table public.miauboxd_social_works
  drop constraint miauboxd_social_works_kind_check,
  add constraint miauboxd_social_works_kind_check check (kind between 0 and 4) not valid;
alter table public.miauboxd_social_reviews
  drop constraint miauboxd_social_reviews_kind_check,
  add constraint miauboxd_social_reviews_kind_check check (kind between 0 and 4) not valid;
alter table public.miauboxd_community_posts
  drop constraint miauboxd_community_posts_kind_check,
  add constraint miauboxd_community_posts_kind_check check (kind between 0 and 4) not valid;

commit;

-- These validations need not hold the short exclusive DDL lock above.
alter table public.miauboxd_social_works validate constraint miauboxd_social_works_kind_check;
alter table public.miauboxd_social_reviews validate constraint miauboxd_social_reviews_kind_check;
alter table public.miauboxd_community_posts validate constraint miauboxd_community_posts_kind_check;
