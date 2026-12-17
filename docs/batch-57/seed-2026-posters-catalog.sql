-- Verified metadata from shared RAWG/OMDb, AniList and IGDB presskit.
-- The cross-provider game links use matching exact titles and release dates.
begin;
with incoming(catalog_id,url,alias_id) as (values
('igdb:52189','https://media.rawg.io/media/games/734/7342a1cd82c8997ec620084ae4c2e7e4.jpg','rawg:972995'),
('igdb:405460','https://media.rawg.io/media/games/c3b/c3bc70310175785b0c9d7bfc93624d5f.jpg','rawg:1019942'),
('igdb:388428','https://media.rawg.io/media/screenshots/63f/63f11e67aedd49060400d959c89692e1.jpg','rawg:1015970'),
('igdb:328275','https://images.igdb.com/igdb/image/upload/t_cover_big/coa6dd.jpg',null),
('imdb:tt33764258','https://m.media-amazon.com/images/M/MV5BNTcyNmJlZmQtNDUwYy00NDBjLTg1NGQtYTY2Y2UxMWM3NmI1XkEyXkFqcGc@._V1_QL75_UX380_CR0,0,380,562_.jpg',null),
('imdb:tt2056785','https://m.media-amazon.com/images/M/MV5BN2JjOGQ1OGMtZmUwYS00YmQ2LTllNzQtZjU2YjY1NzM2NzJjXkEyXkFqcGc@._V1_QL75_UX380_CR0,0,380,562_.jpg',null),
('imdb:tt1764551','https://m.media-amazon.com/images/M/MV5BYWM2ZWFmZGYtYzJmNy00OGQzLThmMWUtOTQ5NDU2NzA5NGM0XkEyXkFqcGc@._V1_QL75_UX380_CR0,0,380,562_.jpg',null),
('imdb:tt22868010','https://m.media-amazon.com/images/M/MV5BOWVjYjU0ZTAtNGVlNi00NGM1LTgzZjctNTZjMjAyYTc4N2VlXkEyXkFqcGc@._V1_QL75_UX380_CR0,4,380,562_.jpg',null),
('anilist:108992','https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx108992-skuOsfmLmMd2.jpg',null),
('anilist:172463','https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx172463-LnXqHzt74SJL.jpg',null),
('anilist:182255','https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx182255-butzrqd4I0aC.jpg',null),
('anilist:182587','https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx182587-fsU8LOjmd7oj.jpg',null),
('anilist:185874','https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx185874-aU3e6tBT6wwA.jpg',null),
('anilist:187062','https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx187062-JuXPEjrLQSeO.png',null),
('anilist:189046','https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx189046-yaHWtS5FII46.jpg',null),
('anilist:195604','https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx195604-tSZcfKbVqSEG.jpg',null),
('anilist:200556','https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx200556-TezRfCQCFLbA.png',null),
('anilist:201090','https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx201090-HzQKUjjvde32.jpg',null),
('anilist:203473','https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/b203473-pzyaqV432Qko.jpg',null),
('anilist:210234','https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx210234-MZaMjdbBzEHz.jpg',null)
)
update public.miauboxd_award_works w set poster_url=i.url
from incoming i join public.miauboxd_award_work_aliases a on a.catalog_id=i.catalog_id and a.year=2026
where w.id=a.work_id and w.year=2026 and coalesce(w.poster_url,'')='' and exists(select 1 from public.miauboxd_award_editions e where e.year=2026 and not e.published);
insert into public.miauboxd_award_work_aliases(work_id,year,kind,catalog_id)
select a.work_id,a.year,a.kind,v.alias_id from (values
('igdb:52189','rawg:972995'),
('igdb:405460','rawg:1019942'),
('igdb:388428','rawg:1015970')
) v(catalog_id,alias_id) join public.miauboxd_award_work_aliases a on a.catalog_id=v.catalog_id and a.year=2026
where exists(select 1 from public.miauboxd_award_editions e where e.year=2026 and not e.published)
on conflict do nothing;
commit;