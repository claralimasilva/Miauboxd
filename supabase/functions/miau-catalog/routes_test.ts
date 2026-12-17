import { catalogRoute, igdbQuery } from "./routes.ts";
function check(value: boolean) { if (!value) throw new Error("assertion failed"); }
Deno.test("allows and canonicalizes public catalog operations", () => {
  const url = catalogRoute("tmdb", "/3/search/movie", {query:"Duna: Parte Três", language:"pt-BR", page:"1"});
  check(url.hostname === "api.themoviedb.org");
  check(url.searchParams.get("include_adult") === "false");
  check(!url.searchParams.has("api_key"));
  check(catalogRoute("rawg", "/api/games/42", {}).hostname === "api.rawg.io");
  check(catalogRoute("omdb", "/", {i:"tt1234567",plot:"short"}).hostname === "www.omdbapi.com");
});
Deno.test("rejects arbitrary URLs, account routes, keys and unbounded queries", () => {
  for (const [provider,path,params] of [
    ["tmdb","/3/account/42",{}],["tmdb","/3/movie/../account",{}],
    ["rawg","https://other.example/",{}],["tmdb","/3/movie/42",{api_key:"secret"}],
    ["omdb","/",{i:"tt42",s:"Duna"}],["rawg","/api/games",{page:"999"}],
    ["omdb","/",{s:"x".repeat(121)}],["tmdb","/3/search/movie",{query:"x",include_adult:"true"}],
  ] as [string,string,Record<string,unknown>][]) {
    let rejected = false;
    try { catalogRoute(provider,path,params); } catch { rejected = true; }
    check(rejected);
  }
});

Deno.test("allows episode external IDs and public storefronts only", () => {
  check(catalogRoute("tmdb", "/3/tv/42/season/1/episode/2", {language:"pt-BR"}).pathname.endsWith("/episode/2"));
  check(catalogRoute("tmdb", "/3/tv/42/external_ids", {}).pathname.endsWith("/external_ids"));
  check(catalogRoute("tmdb", "/3/movie/42/watch/providers", {}).pathname.endsWith("/watch/providers"));
  check(catalogRoute("rawg", "/api/games/42/stores", {}).pathname.endsWith("/stores"));
  let rejected = false;
  try { catalogRoute("rawg", "/api/games/42/achievements", {}); } catch { rejected = true; }
  check(rejected);
});

Deno.test("IGDB accepts only bounded public metadata queries", () => {
  const search = catalogRoute("igdb","/v4/games",{title:'Game "Deluxe"'});
  check(search.hostname === "api.igdb.com");
  check(igdbQuery(search).includes('limit 50;'));
  const time = catalogRoute("igdb","/v4/game_time_to_beats",{id:"123"});
  check(igdbQuery(time).includes("where game_id = 123;"));
  for (const [path, params] of [
    ["/v4/games",{query:"fields *;"}],
    ["/v4/games",{title:"Game",token:"secret"}],
    ["/v4/game_time_to_beats",{id:"1; limit 500;"}],
    ["/v4/accounts",{title:"Game"}],
  ] as [string, Record<string,unknown>][]) {
    let rejected = false;
    try { catalogRoute("igdb",path,params); } catch { rejected = true; }
    check(rejected);
  }
});

Deno.test("allows public cast, artist search and filmography without broadening private access", () => {
  for (const path of ["/3/movie/42/credits", "/3/tv/42/credits", "/3/person/42", "/3/person/42/combined_credits"]) {
    check(catalogRoute("tmdb", path, {language:"pt-BR"}).pathname === path);
  }
  check(catalogRoute("tmdb", "/3/search/person", {query:"Jessy",page:"1"}).searchParams.get("include_adult") === "false");
  for (const path of ["/3/person/0", "/3/person/42/account_states", "/3/person/42/../42", "/3/person/42/changes", "/3/person/42/images"]) {
    let rejected = false;
    try { catalogRoute("tmdb",path,{}); } catch { rejected = true; }
    check(rejected);
  }
});


Deno.test("IGDB metadata uses fixed fields and bounded exact IDs", () => {
  const search = catalogRoute("igdb", "/v4/games", {title:"Game", metadata:"1"});
  const query = igdbQuery(search);
  check(query.includes("cover.image_id"));
  check(query.includes("platforms.name"));
  check(query.includes("limit 15;"));
  const exact = catalogRoute("igdb", "/v4/games", {id:"123"});
  check(igdbQuery(exact).includes("where id = 123; limit 1;"));
  for (const params of [
    {id:"1; limit 500;"},
    {title:"Game",metadata:"2"},
    {title:"Game",metadata:"1",fields:"*"},
    {id:"123",title:"Game"},
  ] as Record<string, unknown>[]) {
    let rejected = false;
    try { catalogRoute("igdb", "/v4/games", params); } catch { rejected = true; }
    check(rejected);
  }
});


Deno.test("external reviews only permit public work routes and fixed critic score fields", () => {
  check(catalogRoute("tmdb", "/3/movie/42/reviews", {language:"pt-BR",page:"1"}).pathname.endsWith("/reviews"));
  check(catalogRoute("tmdb", "/3/tv/42/reviews", {language:"pt-BR",page:"1"}).pathname.endsWith("/reviews"));
  const q = igdbQuery(catalogRoute("igdb", "/v4/games", {id:"42"}));
  check(q.includes("aggregated_rating,aggregated_rating_count,rating,rating_count"));
  for (const path of ["/3/account/42/reviews","/3/tv/42/season/1/reviews","/3/movie/0/reviews"]) {
    let rejected = false;
    try { catalogRoute("tmdb",path,{}); } catch { rejected = true; }
    check(rejected);
  }
});
