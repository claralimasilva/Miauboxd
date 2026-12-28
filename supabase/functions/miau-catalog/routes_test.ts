import { catalogRoute, igdbQuery, openCriticPublicData, ggDealsPublicData, itadLookupId, itadPublicData, itadCacheExpires } from "./routes.ts";
import { omdbNotFound, providerFailure } from "./provider_result.ts";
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


Deno.test("OpenCritic permits only public fixed endpoints and strips review text", () => {
  const search = catalogRoute("opencritic","/game/search",{criteria:"  Hades  "});
  check(search.hostname === "opencritic-api.p.rapidapi.com");
  check(search.searchParams.get("criteria") === "hades");
  check(catalogRoute("opencritic","/game/42",{}).pathname === "/game/42");
  check(catalogRoute("opencritic","/review/game/42",{}).pathname === "/review/game/42");
  for (const [path,params] of [
    ["/game/0",{}], ["/game/42",{key:"secret"}], ["/review/game/42",{page:"99"}],
    ["/game/search",{criteria:"x",url:"https://example.org"}], ["/profile",{}],
  ] as [string,Record<string,unknown>][]) {
    let rejected=false;
    try { catalogRoute("opencritic",path,params); } catch { rejected=true; }
    check(rejected);
  }
  const rows = openCriticPublicData("/review/game/42", [
    {Outlet:{name:"Example"},Authors:[{name:"Author"}],externalUrl:"https://example.com/review",snippet:"copyrighted text",score:90},
    {Outlet:{name:"Bad"},externalUrl:"http://example.com/review"},
    {Outlet:{name:"Bad"},externalUrl:"https://user:secret@example.com"},
  ]) as Record<string,unknown>[];
  check(rows.length === 1 && rows[0].outlet === "Example");
  check(!("snippet" in rows[0]));
  check(!JSON.stringify(rows).includes("secret"));
});

Deno.test("GG.deals uses only exact Brazilian Steam IDs and official GG.deals links", () => {
  const url = catalogRoute("ggdeals","/v1/prices/by-steam-app-id/",{ids:"420",region:"br"});
  check(url.hostname === "api.gg.deals");
  check(!url.searchParams.has("key"));
  for (const params of [{ids:"1,2",region:"br"},{ids:"0",region:"br"},{ids:"420",region:"us"},{ids:"420",region:"br",key:"secret"}]) {
    let rejected=false;
    try { catalogRoute("ggdeals","/v1/prices/by-steam-app-id/",params); } catch { rejected=true; }
    check(rejected);
  }
  const offer = {title:"Game",url:"https://gg.deals/game/game/",prices:{currency:"BRL",currentRetail:"0.00",currentKeyshops:null,historicalRetail:"19.90",historicalKeyshops:"10.00"}};
  const data = ggDealsPublicData("420",{success:true,data:{"420":offer}}) as {offer:Record<string,unknown>};
  check(data.offer.currentRetail === 0 && data.offer.currentKeyshops === null);
  check(data.offer.historicalRetail === 1990);
  check((ggDealsPublicData("420",{success:true,data:{"420":null}}) as {offer:unknown}).offer === null);
  for (const bad of [{...offer,url:"https://evil.example/game/game/"},{...offer,prices:{...offer.prices,currency:"USD"}},{...offer,prices:{...offer.prices,currentRetail:"-1"}},{...offer,prices:{...offer.prices,currentRetail:"NaN"}}]) {
    let rejected=false;
    try { ggDealsPublicData("420",{success:true,data:{"420":bad}}); } catch { rejected=true; }
    check(rejected);
  }
});

Deno.test("ITAD exact Steam ID and original BRL prices stay separate from GG.deals", () => {
  const appId = "420";
  const id = "018d937f-07fc-72ed-8517-d8e24cb1eb22";
  const target = catalogRoute("itad","/games/lookup/v1",{appid:appId,country:"BR"});
  check(target.origin === "https://api.isthereanydeal.com");
  check(target.searchParams.get("appid") === appId);
  check(!target.searchParams.has("key"));
  check(itadLookupId({found:true,game:{id,type:"game"}}) === id);
  check(itadLookupId({found:true,game:{id,type:"dlc"}}) === null);
  check(itadLookupId({found:false}) === null);
  const link = "https://itad.link/018dbf61-5f64-7073-a201-d4d25151bfb0/?ref=example";
  const row = {id,urls:{game:"https://isthereanydeal.com/game/example/info/"},
    current:{price:{amountInt:1990,currency:"BRL"},regular:{amountInt:3990,currency:"BRL"},cut:50,shop:{id:61,name:"Steam"},expiry:null,url:link},
    lowest:{price:{amountInt:990,currency:"BRL"},shop:{name:"Example"}}};
  const result = itadPublicData(appId,id,{prices:[row]});
  check(result.source === "itad" && result.offer.currentRetail === 1990);
  check(result.offer.discount === 50 && result.offer.regularRetail === 3990);
  check(result.offer.dealUrl === link && !("historicalRetail" in result.offer));
  check(itadPublicData(appId,id,{prices:[{...row,current:{...row.current,expiry:"2000-01-01"}}]}).offer.currentRetail === null);
  for (const bad of [{...row,current:{...row.current,shop:{id:35,name:"GOG"}}},{...row,current:{...row.current,price:{amountInt:1990,currency:"USD"}}},{...row,current:{...row.current,url:"https://evil.example/"}},{...row,id:"other"}]) {
    let rejected=false;
    try { itadPublicData(appId,id,{prices:[bad]}); } catch { rejected=true; }
    check(rejected);
  }
  for (const params of [{appid:"0",country:"BR"},{appid:"1",country:"US"},{appid:"1",country:"BR",key:"secret"}]) {
    let rejected=false;
    try { catalogRoute("itad","/games/lookup/v1",params); } catch { rejected=true; }
    check(rejected);
  }
});

Deno.test("ITAD cache never outlives known discount expiry", () => {
  const checkedAt = "2026-12-17T00:00:00.000Z";
  check(itadCacheExpires({checkedAt,offer:{discount:50,expiry:"2026-12-19T00:00:00Z"}}) === "2026-12-19T00:00:00.000Z");
  check(itadCacheExpires({checkedAt,offer:{discount:50,expiry:"2027-01-01T00:00:00Z"}}) === "2026-12-24T00:00:00.000Z");
  check(itadCacheExpires({checkedAt,offer:{discount:50,expiry:null}}) === "2026-12-18T00:00:00.000Z");
  check(itadCacheExpires({checkedAt,offer:{discount:0,expiry:null}}) === "2026-12-18T00:00:00.000Z");
});

Deno.test("a missing work is a 404 answer and never a provider outage", () => {
  for (const provider of ["tmdb","omdb","rawg","opencritic","itad"] as const) {
    const missing = providerFailure(provider,404);
    check(missing.status === 404 && missing.code === "not_found");
  }
  // Fixed endpoints: a 404 there is a broken service, not a missing work.
  for (const provider of ["igdb","ggdeals"] as const) check(providerFailure(provider,404).status === 502);
  check(providerFailure("tmdb",429).status === 429);
  for (const status of [301,400,401,403,500,503]) {
    const failure = providerFailure("tmdb",status);
    check(failure.status === 502 && failure.code === "provider_unavailable");
  }
});

Deno.test("OMDb limits, keys and malformed IDs are not missing works", () => {
  for (const text of ["Movie not found!","Series not found!","Series or season not found!","Episode not found!","Incorrect IMDb ID."]) check(omdbNotFound(text));
  for (const text of ["Request limit reached!","Invalid API key!","No API key provided.","API key not found!","Too many results.","Error getting data.","",null,undefined,{}]) check(!omdbNotFound(text));
});


Deno.test("TMDB similar permits one Portuguese page for exact movie or TV IDs", () => {
  for (const path of ["/3/movie/42/similar", "/3/tv/42/similar"]) {
    const url = catalogRoute("tmdb", path, {language:"pt-BR",page:"1"});
    check(url.origin === "https://api.themoviedb.org");
    check(url.pathname === path);
    check(url.search === "?language=pt-BR&page=1");
  }
  for (const [path,params] of [
    ["/3/movie/0/similar",{language:"pt-BR",page:"1"}],
    ["/3/movie/042/similar",{language:"pt-BR",page:"1"}],
    ["/3/tv/42/season/1/similar",{language:"pt-BR",page:"1"}],
    ["/3/person/42/similar",{language:"pt-BR",page:"1"}],
    ["/3/movie/42/similar",{language:"pt-BR",page:"2"}],
    ["/3/movie/42/similar",{language:"en-US",page:"1"}],
    ["/3/movie/42/similar",{language:"pt-BR",page:"1",api_key:"secret"}],
    ["/3/movie/42/similar",{language:"pt-BR",page:"1",query:"title"}],
    ["/3/movie/42/similar",{language:"pt-BR"}],
  ] as [string,Record<string,unknown>][]) {
    let rejected = false;
    try { catalogRoute("tmdb",path,params); } catch { rejected = true; }
    check(rejected);
  }
});


Deno.test("similar uses the real gateway handler with fake auth, quota, cache and TMDB", async () => {
  // The CI command grants neither network nor environment access. Capture the
  // actual handler before importing it, rather than opening an HTTP listener.
  const originalServe = Deno.serve;
  const originalGet = Deno.env.get;
  const originalFetch = globalThis.fetch;
  let handler: ((request: Request) => Response | Promise<Response>) | undefined;
  const secret = "synthetic-tmdb-secret";
  const service = "synthetic-service-role";
  const anon = "synthetic-anon";
  const base = "https://fixture.invalid";
  const cache = new Map<string, unknown>();
  const quotas: {p_scope:string;p_limit:number}[] = [];
  const upstream: string[] = [];
  let denyQuota = false;
  let authCalls = 0;
  const env: Record<string,string> = {
    SUPABASE_URL:base,
    SUPABASE_SERVICE_ROLE_KEY:service,
    SUPABASE_ANON_KEY:anon,
    MIAU_TMDB_KEY:secret,
    MIAU_CATALOG_ENABLED:"true",
    MIAU_CATALOG_GUEST_ENABLED:"true",
  };
  const json = (value: unknown, status = 200) =>
    new Response(JSON.stringify(value), {status,headers:{"Content-Type":"application/json"}});
  try {
    check(Reflect.set(Deno, "serve", (callback: typeof handler) => {
      check(typeof callback === "function");
      handler = callback;
      return {};
    }));
    check(Reflect.set(Deno.env, "get", (name: string) => env[name]));
    globalThis.fetch = (async (input: URL | Request | string, init?: RequestInit) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      const headers = new Headers(init?.headers);
      check(init?.redirect === "error");
      if (url.origin === base) {
        if (url.pathname === "/auth/v1/user") {
          authCalls++;
          check(headers.get("apikey") === anon);
          return headers.get("authorization") === "Bearer synthetic-user"
            ? json({id:"synthetic-user-id",is_anonymous:false})
            : json({},401);
        }
        check(headers.get("authorization") === "Bearer "+service);
        check(headers.get("apikey") === service);
        if (url.pathname === "/rest/v1/rpc/miau_catalog_reserve") {
          const args = JSON.parse(String(init?.body));
          quotas.push(args);
          return json(!denyQuota);
        }
        if (url.pathname === "/rest/v1/miau_catalog_cache") {
          if (init?.method === "POST") {
            const row = JSON.parse(String(init.body));
            check(!JSON.stringify(row).includes(secret));
            cache.set(row.cache_key,row.payload);
            return new Response(null,{status:201});
          }
          const key = url.searchParams.get("cache_key")!.slice(3);
          return json(cache.has(key) ? [{payload:cache.get(key)}] : []);
        }
      }
      // No real fetch fallback: only these two exact upstream paths exist.
      check(url.origin === "https://api.themoviedb.org");
      check(["/3/movie/42/similar","/3/tv/42/similar"].includes(url.pathname));
      check(url.searchParams.get("api_key") === secret);
      check(url.searchParams.get("language") === "pt-BR");
      check(url.searchParams.get("page") === "1");
      check([...url.searchParams.keys()].length === 3);
      check(!headers.has("authorization") && !headers.has("apikey"));
      upstream.push(url.pathname);
      return json({page:1,results:[{id:99,title:"Fixture"}]});
    }) as typeof fetch;
    await import("./index.ts");
    if (!handler) throw new Error("real gateway handler not captured");
    const invoke = handler as (request: Request) => Response | Promise<Response>;
    const request = (path: string, params: Record<string,unknown>, auth?: string) =>
      invoke(new Request(base+"/miau-catalog",{
        method:"POST",
        headers:{"Content-Type":"application/json",apikey:anon,...(auth ? {authorization:auth} : {})},
        body:JSON.stringify({provider:"tmdb",path,params}),
      }));
    const params = {language:"pt-BR",page:"1"};
    // Authenticated and guest requests both pass through existing limits.
    const movie = await request("/3/movie/42/similar",params,"Bearer synthetic-user");
    check(movie.status === 200 && movie.headers.get("X-Miau-Public-Catalog") === "1");
    const movieData = await movie.text();
    check(JSON.parse(movieData).results[0].id === 99 && !movieData.includes(secret));
    check(authCalls === 1);
    check(quotas.some(row=>row.p_scope.startsWith("user:") && row.p_limit === 150));
    check(quotas.some(row=>row.p_scope === "provider:tmdb" && row.p_limit === 4000));
    check(upstream.join(",") === "/3/movie/42/similar");
    check(cache.size === 1);

    const tv = await request("/3/tv/42/similar",params);
    check(tv.status === 200 && (await tv.json()).results[0].id === 99);
    check(upstream.join(",") === "/3/movie/42/similar,/3/tv/42/similar");
    check(cache.size === 2);
    check(quotas.some(row=>row.p_scope === "guest:all" && row.p_limit === 750));
    check(quotas.some(row=>row.p_scope === "guest-provider:tmdb" && row.p_limit === 400));
    const previousProviderCharges = quotas.filter(row=>row.p_scope === "provider:tmdb").length;
    check((await request("/3/tv/42/similar",{page:"1",language:"pt-BR"})).status === 200);
    check(upstream.length === 2);
    check(quotas.filter(row=>row.p_scope === "provider:tmdb").length === previousProviderCharges);

    const previousQuotas = quotas.length;
    for (const [path, invalid] of [
      ["/3/movie/42/similar",{...params,page:"2"}],
      ["/3/tv/42/similar",{...params,query:"title"}],
      ["/3/tv/42/similar",{...params,api_key:"attacker"}],
      ["/3/tv/42/season/1/similar",params],
      ["/3/movie/42/similar?x=1",params],
      ["https://other.invalid/3/movie/42/similar",params],
    ] as [string,Record<string,unknown>][]) {
      const result = await request(path,invalid);
      check(result.status === 400 && (await result.json()).error === "invalid_catalog_request");
    }
    check(quotas.length === previousQuotas && upstream.length === 2);
    check((await request("/3/movie/42/similar",params,"Bearer invalid")).status === 401);
    check(upstream.length === 2);
    denyQuota = true;
    const limited = await request("/3/tv/42/similar",params);
    check(limited.status === 429 && limited.headers.has("Retry-After"));
    check(upstream.length === 2 && cache.size === 2);
  } finally {
    globalThis.fetch = originalFetch;
    check(Reflect.set(Deno.env, "get", originalGet));
    check(Reflect.set(Deno, "serve", originalServe));
  }
});
