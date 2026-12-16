import { catalogRoute } from "./routes.ts";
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
