-- Second batch of API-confirmed artwork. OMDb exact IMDb IDs.
-- RAWG Samson matches the Steam title and date; RE9: Requiem is the same main game
-- (store date 26 Feb, global date 27 Feb). Preserve the existing title and date.
begin;
update public.miauboxd_award_works w set poster_url=v.url from (values
('imdb:tt26735622','https://m.media-amazon.com/images/M/MV5BZjJlMDFmOWMtY2NhZS00MzAwLWFiOWQtNzBiZDNiOWRiMDA4XkEyXkFqcGc@._V1_QL75_UX380_CR0,4,380,562_.jpg'),
('imdb:tt6341826','https://m.media-amazon.com/images/M/MV5BYjNhNjQ2Y2ItMGM5ZC00OWE4LWEwZjItOWM5ZTdkYmYyZjE5XkEyXkFqcGc@._V1_QL75_UX380_CR0,4,380,562_.jpg'),
('imdb:tt34459219','https://m.media-amazon.com/images/M/MV5BZTQ3ZWQ4YTctMTI0OC00NmI5LWFlNjgtNjhhMDQxYjUxYTQyXkEyXkFqcGc@._V1_QL75_UX380_CR0,4,380,562_.jpg'),
('imdb:tt28682323','https://m.media-amazon.com/images/M/MV5BZGQ2ZDJlMjgtYmMwNi00MjAxLWIzOWYtMzE0YTFjZWYyNmEzXkEyXkFqcGc@._V1_QL75_UX380_CR0,4,380,562_.jpg'),
('imdb:tt32252887','https://m.media-amazon.com/images/M/MV5BZmRhNWU3MGEtNzAyOS00ZjkzLTk2NmQtNTZkZjhjOGVlZDVlXkEyXkFqcGc@._V1_SX300.jpg'),
('imdb:tt35495058','https://m.media-amazon.com/images/M/MV5BNzYwNzgwNGYtZDY5Zi00ODIxLTg5MjEtOWM1ZTY0NDJhZGVlXkEyXkFqcGc@._V1_QL75_UY562_CR35,0,380,562_.jpg'),
('imdb:tt31937954','https://m.media-amazon.com/images/M/MV5BODhmMjRmYjctYjAyNy00MTgzLWE4ZWUtNDI3MmQ4MzE2NTg4XkEyXkFqcGc@._V1_SX300.jpg'),
('imdb:tt36849871','https://m.media-amazon.com/images/M/MV5BOTk4NThjNzgtMjVjNi00MjdjLWE1NDctMzRhNTI1Y2RiN2NkXkEyXkFqcGc@._V1_QL75_UY562_CR4,0,380,562_.jpg'),
('imdb:tt14786934','https://m.media-amazon.com/images/M/MV5BMGJiZTM2ZmItMGRiZC00NzgwLTk3M2QtNDI1ZmYxOTJkOGI3XkEyXkFqcGc@._V1_QL75_UY562_CR35,0,380,562_.jpg'),
('imdb:tt30923123','https://m.media-amazon.com/images/M/MV5BMTMxNzkxMjEtMzQ0MC00Zjc5LThkZjMtZmYyZjliMjdiNzg1XkEyXkFqcGc@._V1_QL75_UX380_CR0,0,380,562_.jpg'),
('imdb:tt36958533','https://m.media-amazon.com/images/M/MV5BNzQ1ZjQ5NjAtOTE3NS00OGU0LTgyODgtY2Q2N2NjMzI3M2UxXkEyXkFqcGc@._V1_QL75_UX380_CR0,0,380,562_.jpg'),
('steam:3764200','https://media.rawg.io/media/games/ed6/ed613937e113a4d43fa0db771e527a2f.jpg'),
('steam:3634520','https://media.rawg.io/media/games/89d/89dd76fda9a181482f32fc02f3f63164.jpeg')
) v(catalog_id,url) join public.miauboxd_award_work_aliases a on a.catalog_id=v.catalog_id and a.year=2026
where w.id=a.work_id and w.year=2026 and coalesce(w.poster_url,'')='' and exists(select 1 from public.miauboxd_award_editions where year=2026 and not published);
insert into public.miauboxd_award_work_aliases(work_id,year,kind,catalog_id)
select a.work_id,a.year,a.kind,v.alias_id from (values
('steam:3764200','rawg:1004511'),
('steam:3634520','rawg:1015342')
) v(catalog_id,alias_id) join public.miauboxd_award_work_aliases a on a.catalog_id=v.catalog_id and a.year=2026
where exists(select 1 from public.miauboxd_award_editions where year=2026 and not published)
on conflict do nothing;
commit;