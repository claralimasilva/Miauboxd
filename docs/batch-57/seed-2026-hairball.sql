-- Bola de Pelo 2026: draft selection, not a strict global bottom-six ranking.
-- Only entries with sufficiently documented sample sizes are approved.
-- Pending entries require rating count verification. Do not publish the ballot.
begin;
do $seed$
declare r record; w uuid; frozen boolean;
begin
 select published into frozen from public.miauboxd_award_editions where year=2026 for update;
 if not found or frozen then raise exception 'Expected draft 2026 edition'; end if;
 for r in select * from (values
    ('worst_film','film','Psycho Killer','2026-02-20','imdb:tt1764551','https://www.rottentomatoes.com/m/psycho_killer','approved'),
    ('worst_film','film','The Strangers: Chapter 3','2026-02-06','imdb:tt28682323','https://www.rottentomatoes.com/m/the_strangers_chapter_3','approved'),
    ('worst_film','film','Return to Silent Hill','2026-01-23','imdb:tt22868010','https://www.rottentomatoes.com/m/return_to_silent_hill','approved'),
    ('worst_film','film','The Breadwinner','2026-05-29','imdb:tt34459219','https://www.rottentomatoes.com/m/the_breadwinner_2026','approved'),
    ('worst_film','film','In the Blink of an Eye','2026-02-27','imdb:tt6341826','https://www.rottentomatoes.com/m/in_the_blink_of_an_eye_2026','approved'),
    ('worst_film','film','Balls Up','2026-04-15','imdb:tt26735622','https://www.rottentomatoes.com/m/balls_up_2026','approved'),
    ('worst_series','series','Vanished','2026-02-01','imdb:tt36958533','https://www.imdb.com/title/tt36958533/','approved'),
    ('worst_series','series','Finding Her Edge','2026-01-22','imdb:tt35495058','https://www.seriescharts.com/Title/tt35495058','approved'),
    ('worst_series','series','The Audacity','2026-04-12','imdb:tt30923123','https://www.imdb.com/title/tt30923123/ratings','approved'),
    ('worst_series','series','Marshals','2026-03-01','imdb:tt36849871','https://www.imdb.com/title/tt36849871/ratings/','pending'),
    ('worst_series','series','Scarpetta','2026-03-11','imdb:tt14786934','https://www.imdb.com/title/tt14786934/','approved'),
    ('worst_series','series','Imperfect Women','2026-03-18','imdb:tt31937954','https://www.imdb.com/title/tt31937954/','approved'),
    ('worst_anime','anime','Oedo Fire Slayer - The Legend of Phoenix','2026-01-11','anilist:187062','https://anilist.co/anime/187062/Hikuidori','pending'),
    ('worst_anime','anime','Monster Eater','2026-04-02','anilist:210234','https://anilist.co/anime/210234/Mamonogurai-no-Boukensha','pending'),
    ('worst_anime','anime','Mebius Dust','2026-07-09','anilist:108992','https://anilist.co/anime/108992/Mebius-Dust/','pending'),
    ('worst_anime','anime','GHOST CONCERT: missing Songs','2026-04-05','anilist:201090','https://anilist.co/anime/201090','pending'),
    ('worst_anime','anime','High School! Kimengumi (2026)','2026-01-09','anilist:200556','https://myshiori.eu/pt-br/anime/200556','pending'),
    ('worst_anime','anime','Horror Collector','2026-10-10','anilist:203473','https://anilist.co/anime/203473','pending'),
    ('worst_game','game','Code Violet','2026-01-10','igdb:328275','https://www.metacritic.com/game/code-violet/','pending'),
    ('worst_game','game','Tokyo Scramble','2026-02-11','igdb:388428','https://www.metacritic.com/game/tokyo-scramble/','pending'),
    ('worst_game','game','1348 Ex Voto','2026-03-12','steam:1895900','https://www.metacritic.com/game/1348-ex-voto/','pending'),
    ('worst_game','game','Samson: A Tyndalston Story','2026-04-08','steam:3634520','https://www.pushsquare.com/news/2026/09/i-know-the-response-to-this-noir-action-game-has-been-bad-but-im-still-hopeful-for-its-ps5-release','pending'),
    ('worst_game','game','Highguard','2026-01-26','steam:4128260','https://www.metacritic.com/game/highguard/','pending'),
    ('worst_game','game','Agefield High: Rock the School','2026-08-12','steam:3562580','https://www.metacritic.com/game/agefield-high-rock-the-school/','pending')
 ) as v(category_key,kind,title,release_date,catalog_id,evidence_url,moderation)
 loop
  select work_id into w from public.miauboxd_award_work_aliases
   where year=2026 and kind=r.kind and catalog_id=r.catalog_id;
  if not found then
   insert into public.miauboxd_award_works(year,kind,title,release_date,evidence_url)
    values(2026,r.kind,r.title,r.release_date::date,r.evidence_url)
    returning id into w;
   insert into public.miauboxd_award_work_aliases(work_id,year,kind,catalog_id)
    values(w,2026,r.kind,r.catalog_id);
  end if;
  insert into public.miauboxd_award_nominees(year,category_key,kind,work_id,moderation,origin)
    values(2026,r.category_key,r.kind,w,r.moderation,'rating')
    on conflict(year,category_key,work_id) do nothing;
 end loop;
end $seed$;
commit;
