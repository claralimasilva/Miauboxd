// Call only after Supabase Auth has verified this exact bearer and returned its user.
// Prevent the dedicated Viagens OAuth token from using this unrelated service.
function outsideViagensOAuth(authorization: string,verifiedId: string) {
  try {
    if(typeof authorization!=="string"||!authorization.startsWith("Bearer "))return false;
    const p=authorization.slice(7).split(".");
    if(p.length!==3||!p[1]||!/^[A-Za-z0-9_-]+$/.test(p[1]))return false;
    const b=p[1].replace(/-/g,"+").replace(/_/g,"/");
    const claims=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(b.padEnd(Math.ceil(b.length/4)*4,"=")),c=>c.charCodeAt(0))));
    return claims.sub===verifiedId && claims.client_id!=="3bee197a-a755-40b8-aee8-c755012e040e";
  }catch{return false;}
}
import { catalogRoute, igdbQuery, openCriticPublicData, ggDealsPublicData, itadLookupId, itadPublicData, itadCacheExpires, type Provider } from "./routes.ts";
import { omdbNotFound, providerFailure } from "./provider_result.ts";
import { MangaVerifyError, boundedText, cachedManga, fetchVerifiedManga, mangaVerifyRequest, type MangaProvider, type MangaVerification } from "./manga_verify.ts";

const origin = "https://miauboxd.vercel.app";
const limits: Record<Provider, number> = {tmdb: 4000, omdb: 800, rawg: 550, igdb: 600, opencritic: 180, ggdeals: 400, itad: 100};
const names: Record<Exclude<Provider,"igdb">, string> = {tmdb:"MIAU_TMDB_KEY", omdb:"MIAU_OMDB_KEY", rawg:"MIAU_RAWG_KEY", opencritic:"MIAU_OPENCRITIC_KEY", ggdeals:"MIAU_GGDEALS_KEY", itad:"MIAU_ITAD_KEY"};
const pending = new Map<string, Promise<unknown>>();
const burstLimits: Record<Provider, number> = {tmdb: 45, omdb: 12, rawg: 10, igdb: 12, opencritic: 6, ggdeals: 40, itad: 10};
const minuteBucket = () => new Date().toISOString().slice(0,16);
const untilUtcTomorrow = () => Math.max(1,Math.ceil((Date.parse(new Date().toISOString().slice(0,10)+"T00:00:00Z")+86400000-Date.now())/1000));
const cors = {
  "Access-Control-Allow-Origin": origin,
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Expose-Headers": "X-Miau-Public-Catalog, Retry-After",
  "Vary": "Origin",
  "Cache-Control": "no-store",
};
class Failure extends Error {
  constructor(public status: number, public code: string, public retryAfter?: number) { super(code); }
}
function reply(status: number, body: unknown, retryAfter?: number) {
  return new Response(JSON.stringify(body), {status, headers:{...cors,"Content-Type":"application/json",...(status === 200 ? {"X-Miau-Public-Catalog":"1"} : {}),...(retryAfter ? {"Retry-After":String(retryAfter)} : {})}});
}
async function hash(value: string) {
  const bytes = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value)));
  return [...bytes].map(b => b.toString(16).padStart(2,"0")).join("");
}
function config(name: string) {
  const value = Deno.env.get(name);
  if (!value) throw new Failure(503,"catalog_unavailable");
  return value;
}
async function db(path: string, method = "GET", body?: unknown) {
  const key = config("SUPABASE_SERVICE_ROLE_KEY");
  const result = await fetch(config("SUPABASE_URL") + "/rest/v1/" + path, {
    method, headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json",
      ...(["miau_catalog_cache","miau_catalog_igdb_token","miauyomi_verified_manga_cache"].includes(path) && method === "POST" ? {Prefer:"resolution=merge-duplicates,return=minimal"} : {})},
    body:body === undefined ? undefined : JSON.stringify(body),
    redirect:"error", signal:AbortSignal.timeout(8000),
  });
  if (!result.ok) throw new Failure(503,"catalog_unavailable");
  const raw = await result.text();
  return raw ? JSON.parse(raw) : null;
}
async function reserve(scope: string, limit: number, code = "catalog_quota", retryAfter = 60) {
  if (await db("rpc/miau_catalog_reserve","POST",{p_scope:scope,p_limit:limit}) !== true) {
    throw new Failure(429,code,retryAfter);
  }
}
type IgdbToken = {access_token: string, expires_at: string, generation: string};
let tokenInFlight: Promise<IgdbToken> | null = null;
async function readIgdbToken(): Promise<IgdbToken | null> {
  const rows = await db("miau_catalog_igdb_token?select=access_token,expires_at,generation&singleton=eq.true&limit=1");
  const row = Array.isArray(rows) ? rows[0] : null;
  return row && typeof row.access_token === "string" &&
    Date.parse(row.expires_at) > Date.now()+120000 ? row : null;
}
async function igdbToken(): Promise<IgdbToken> {
  if (tokenInFlight) return tokenInFlight;
  const task = (async () => {
    const current = await readIgdbToken();
    if (current) return current;
    // One renewal per minute globally, and at most ten/day, to avoid
    // invalidating older Twitch tokens during cold starts or failures.
    await reserve("igdb-token:"+minuteBucket(),1);
    await reserve("igdb-token:day",10);
    const response = await fetch("https://id.twitch.tv/oauth2/token",{
      method:"POST", redirect:"error", signal:AbortSignal.timeout(10000),
      body:new URLSearchParams({client_id:config("MIAU_IGDB_CLIENT_ID"),
        client_secret:config("MIAU_IGDB_CLIENT_SECRET"),grant_type:"client_credentials"}),
    });
    if (!response.ok) throw new Failure(503,"igdb_auth_unavailable");
    const data = await response.json();
    if (typeof data.access_token !== "string" || !data.access_token ||
        !Number.isFinite(data.expires_in) || data.expires_in <= 120) throw new Failure(502,"provider_invalid");
    const row = {access_token:data.access_token,expires_at:new Date(Date.now()+data.expires_in*1000).toISOString(),generation:crypto.randomUUID()};
    await db("miau_catalog_igdb_token","POST",{singleton:true,...row});
    return row;
  })();
  tokenInFlight = task;
  try { return await task; } finally { tokenInFlight = null; }
}
async function fetchIgdb(target: URL): Promise<Response> {
  const clientId = config("MIAU_IGDB_CLIENT_ID");
  const token = await igdbToken();
  await reserve("igdb-second:"+new Date().toISOString().slice(0,19),2);
  const response = await fetch("https://api.igdb.com"+target.pathname,{
    method:"POST",redirect:"error",signal:AbortSignal.timeout(12000),
    headers:{"Client-ID":clientId,Authorization:"Bearer "+token.access_token,
      Accept:"application/json","Content-Type":"text/plain"},
    body:igdbQuery(target),
  });
  if (response.status === 401) {
    // Only invalidate the token generation that failed; never a newer token.
    await db("miau_catalog_igdb_token?generation=eq."+token.generation,"DELETE");
  }
  // No immediate retry: next request can renew within the durable quota.
  return response;
}
async function publicData(provider: Provider, target: URL, cacheKey: string, guest: boolean, maxAgeMs?: number): Promise<unknown> {
  if (provider === "ggdeals" && Deno.env.get("MIAU_GGDEALS_ENABLED") !== "true") throw new Failure(503,"catalog_unavailable");
  // Keep ITAD unavailable until the provider authorizes this use and its quota is confirmed.
  if (provider === "itad" && (guest || Deno.env.get("MIAU_ITAD_APPROVED") !== "true" || Deno.env.get("MIAU_ITAD_ENABLED") !== "true")) throw new Failure(503,"catalog_unavailable");
  // Disable OpenCritic even when a previous response remains cached.
  if (provider === 'opencritic' && (guest || Deno.env.get('MIAU_OPENCRITIC_ENABLED') !== 'true')) throw new Failure(503,'catalog_unavailable');
  const cached = await db("miau_catalog_cache?select=payload&cache_key=eq."+cacheKey+
    "&expires_at=gt."+encodeURIComponent(new Date().toISOString())+"&limit=1");
  if (Array.isArray(cached) && cached.length) {
    const payload = cached[0].payload;
    const checked = Date.parse(payload?.checkedAt ?? "");
    if (maxAgeMs === undefined || (Number.isFinite(checked) && checked <= Date.now() && Date.now()-checked < maxAgeMs)) return payload;
  }
  const active = pending.get(cacheKey);
  if (active) return active;
  const task = (async () => {
    const secret = provider === 'igdb' ? null : config(names[provider]);
    await reserve('burst:'+provider+':'+minuteBucket(), burstLimits[provider]);
    if (guest) {
      // Only real cache misses spend the global daily visitor allocation.
      // Provider caps remain unchanged; authenticated traffic has its own cap.
      await reserve('guest:all',750,'guest_daily_quota',untilUtcTomorrow());
      await reserve('guest-provider:'+provider,Math.floor(limits[provider]/10),'guest_provider_quota',untilUtcTomorrow());
    }
    if (provider === "itad") {
      const key = secret!;
      const appId = target.searchParams.get("appid")!;
      const get = async (url: URL, body?: string[]) => {
        // A conservative daily and minute cap counts BOTH lookup and overview requests.
        await reserve("itad-request:day",100,"itad_quota",untilUtcTomorrow());
        await reserve("itad-request:"+minuteBucket(),10,"itad_quota",60);
        const response = await fetch(url, {
          method:body ? "POST" : "GET", redirect:"error", signal:AbortSignal.timeout(12000),
          headers:{"ITAD-API-Key":key,"Accept":"application/json",...(body ? {"Content-Type":"application/json"} : {})},
          ...(body ? {body:JSON.stringify(body)} : {}),
        });
        if (!response.ok) {
          const retry = Number(response.headers.get("Retry-After"));
          const failure = providerFailure(provider,response.status);
          throw new Failure(failure.status,failure.code,response.status === 429 ? Math.max(60,Number.isFinite(retry) ? retry : 60) : undefined);
        }
        const reader = response.body?.getReader();
        if (!reader) throw new Failure(502,"provider_invalid");
        const decoder = new TextDecoder();
        let raw = "",size=0;
        while (true) {
          const {done,value}=await reader.read();
          if (done) break;
          size += value.byteLength;
          if (size>1500000) { await reader.cancel(); throw new Failure(502,"provider_invalid"); }
          raw += decoder.decode(value,{stream:true});
        }
        raw += decoder.decode();
        if (raw.includes(key) || raw.includes(encodeURIComponent(key))) throw new Failure(502,"provider_invalid");
        return JSON.parse(raw);
      };
      const id = itadLookupId(await get(target));
      const row = id === null ? {source:"itad",appId,region:"br",checkedAt:new Date().toISOString(),offer:null} : itadPublicData(appId,id,await get(new URL("https://api.isthereanydeal.com/games/overview/v2?country=BR&vouchers=false&shops=61"),[id]));
      await db("miau_catalog_cache","POST",{cache_key:cacheKey,payload:row,expires_at:itadCacheExpires(row)});
      return row;
    }
    if (provider === "opencritic") {
      if (await db("rpc/miau_opencritic_reserve","POST",{p_search:target.pathname === "/game/search"}) !== true) {
        throw new Failure(429,"opencritic_quota",60);
      }
    } else if (provider === "ggdeals") {
      if (await db("rpc/miau_ggdeals_reserve","POST",{p_guest:guest}) !== true) throw new Failure(429,"ggdeals_quota",60);
    } else await reserve("provider:"+provider, limits[provider]);
    const upstream = new URL(target);
    if (secret !== null && provider !== "opencritic") upstream.searchParams.set(provider === "tmdb" ? "api_key" : provider === "omdb" ? "apikey" : "key",secret);
    const response = provider === "igdb" ? await fetchIgdb(target) : await fetch(upstream, {
      redirect:"error",signal:AbortSignal.timeout(12000),
      ...(provider === "opencritic" ? {headers:{"X-RapidAPI-Host":"opencritic-api.p.rapidapi.com","X-RapidAPI-Key":secret!,"Accept":"application/json"}} : {}),
    });
    if (!response.ok) {
      const failure = providerFailure(provider,response.status);
      throw new Failure(failure.status,failure.code);
    }
    const reader = response.body?.getReader();
    if (!reader) throw new Failure(502,"provider_invalid");
    const decoder = new TextDecoder();
    let raw = "", size = 0;
    while (true) {
      const {done,value} = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > 1500000) {
        await reader.cancel();
        throw new Failure(502,"provider_invalid");
      }
      raw += decoder.decode(value,{stream:true});
    }
    raw += decoder.decode();
    const data = JSON.parse(raw);
    if (provider === "ggdeals") {
      if (secret && (raw.includes(secret) || raw.includes(encodeURIComponent(secret)))) throw new Failure(502,"provider_invalid");
      const row = ggDealsPublicData(target.searchParams.get("ids")!,data);
      await db("miau_catalog_cache","POST",{cache_key:cacheKey,payload:row,expires_at:new Date(Date.now()+24*60*60*1000).toISOString()});
      return row;
    }
    if (provider === "opencritic") {
      if (secret && (raw.includes(secret) || raw.includes(encodeURIComponent(secret)))) throw new Failure(502,"provider_invalid");
      const rows = openCriticPublicData(target.pathname, data);
      await db("miau_catalog_cache","POST",{cache_key:cacheKey,payload:rows,expires_at:new Date(Date.now()+24*60*60*1000).toISOString()});
      return rows;
    }
    if (!data || typeof data !== "object" || (provider === "igdb" ? !Array.isArray(data) : Array.isArray(data))) throw new Failure(502,"provider_invalid");
    if (provider === "igdb") {
      // Return only expected public fields; no tokens or arbitrary provider fields.
      const fields = target.pathname === "/v4/games" ? ["id","name","first_release_date"] : ["game_id","hastily","normally","completely","count"];
      const detailed = target.pathname === "/v4/games" && (target.searchParams.has("id") || target.searchParams.get("metadata") === "1");
      const rows = data.slice(0,50).filter((row: unknown) => row && typeof row === "object").map((row: Record<string,unknown>) => {
        const basic = Object.fromEntries(fields.filter(k=>typeof row?.[k] === "number" || (k === "name" && typeof row?.[k] === "string")).map(k=>[k,row[k]]));
        if (!detailed) return basic;
        const names = (value: unknown) => Array.isArray(value) ? value.slice(0,30).filter(v=>v && typeof v.name === "string").map(v=>({name:v.name.slice(0,150)})) : [];
        const image = (row.cover as Record<string,unknown> | null)?.image_id;
        return {
          ...basic,
          ...Object.fromEntries(["aggregated_rating","aggregated_rating_count","rating","rating_count"].filter(k=>typeof row[k] === "number").map(k=>[k,row[k]])),
          ...(typeof row.summary === "string" ? {summary:row.summary.slice(0,12000)} : {}),
          ...(typeof row.url === "string" && /^https:\/\/(www\.)?igdb\.com\/games\/[a-z0-9-]+$/i.test(row.url) ? {url:row.url} : {}),
          ...(typeof image === "string" && /^[a-z0-9_]+$/i.test(image) ? {cover:{image_id:image}} : {}),
          platforms:names(row.platforms), genres:names(row.genres),
        };
      });
      await db("miau_catalog_cache","POST",{cache_key:cacheKey,payload:rows,expires_at:new Date(Date.now()+24*60*60*1000).toISOString()});
      return rows;
    }
    // RAWG's pagination links may include the actual upstream API key.
    delete data.next;
    delete data.previous;
    if (provider === "omdb" && data.Response === "False" && !omdbNotFound(data.Error)) {
      throw new Failure(502,"provider_unavailable");
    }
    const serialized = JSON.stringify(data);
    if (secret !== null && (serialized.includes(secret) || serialized.includes(encodeURIComponent(secret)))) {
      throw new Failure(502,"provider_invalid");
    }
    const search = target.searchParams.has("query") || target.searchParams.has("search") || target.searchParams.has("s");
    const ttl = search ? 15*60*1000 : 6*60*60*1000;
    await db("miau_catalog_cache","POST",{cache_key:cacheKey,payload:data,expires_at:new Date(Date.now()+ttl).toISOString()});
    return data;
  })();
  pending.set(cacheKey,task);
  try { return await task; } finally { pending.delete(cacheKey); }
}

// Separate verified manga route: unlike guest metadata endpoints, this must
// authenticate the caller's live Miauyomi OAuth session in Postgres itself.
// The caller token is forwarded only to its own Supabase project, never upstream.
async function mangaGuard(auth:string|null,userId:string|null) {
  if(!auth || userId===null)throw new Failure(401,"invalid_session");
  const check=await fetch(config("SUPABASE_URL")+"/rest/v1/rpc/miauboxd_miauyomi_verify_catalog_v1",{
    method:"POST",redirect:"error",signal:AbortSignal.timeout(8000),
    headers:{Authorization:auth,apikey:config("SUPABASE_ANON_KEY"),"Content-Type":"application/json"},
    body:"{}",
  });
  if(check.status===401)throw new Failure(401,"invalid_session");
  if(check.status===403)throw new Failure(403,"invalid_session");
  if(!check.ok)throw new Failure(503,"catalog_unavailable");
  let verified:unknown;
  try{verified=JSON.parse(await boundedText(check,128,503,"catalog_unavailable"))}catch{throw new Failure(503,"catalog_unavailable")}
  if(verified!==true)throw new Failure(403,"invalid_session");
}
const mangaPending=new Map<string,Promise<MangaVerification>>();
async function verifiedManga(provider:MangaProvider,id:string,userId:string,auth:string|null):Promise<MangaVerification>{
  // Even a cache hit must re-check session, scope and gate; cache rows never
  // include owner data and may not be populated by authenticated app roles.
  await mangaGuard(auth,userId);
  const userKey=await hash(userId);
  await reserve("yv:um:"+userKey+":"+minuteBucket(),20,"catalog_quota",60);
  await reserve("yv:ud:"+userKey,100,"catalog_quota",untilUtcTomorrow());
  const cacheKey=provider+":"+id;
  const read=async()=>{
    const rows=await db("miauyomi_verified_manga_cache?select=metadata,expires_at&provider=eq."+provider+"&catalog_id=eq."+id+
      "&expires_at=gt."+encodeURIComponent(new Date().toISOString())+"&limit=1");
    const row=Array.isArray(rows)&&rows.length===1?rows[0]:null;
    if(!row)return null;
    const expires=Date.parse(row.expires_at);
    if(!Number.isFinite(expires)||expires<=Date.now()||expires>Date.now()+15*60*1000)return null;
    return cachedManga(provider,id,row.metadata);
  };
  const cached=await read();
  if(cached){await mangaGuard(auth,userId);return cached;}
  const existing=mangaPending.get(cacheKey);
  let data:MangaVerification;
  if(existing)data=await existing;
  else{
    const task=(async()=>{
      await reserve("miauyomi-verify:provider:"+provider+":"+minuteBucket(),5,"catalog_quota",60);
      await reserve("miauyomi-verify:provider:"+provider,300,"catalog_quota",untilUtcTomorrow());
      const metadata=await fetchVerifiedManga(provider,id);
      // A 200 means the verified projection exists in the server-only cache
      // consumed by the eventual prepare RPC. Failed writes fail closed.
      await db("miauyomi_verified_manga_cache","POST",{
        provider,catalog_id:id,metadata,expires_at:new Date(Date.now()+15*60*1000).toISOString()
      });
      return metadata;
    })();
    mangaPending.set(cacheKey,task);
    try{data=await task;}finally{mangaPending.delete(cacheKey)}
  }
  // A provider request can outlive a logout, gate change or OAuth revocation.
  // Re-check the same caller session before delivery. The data cached above
  // is public provider metadata, never owner information.
  await mangaGuard(auth,userId);
  return data;
}

// Administrative scheduler entry point. Same cache and upstream quotas as
// interactive requests. No user token, title guesses or user-supplied IDs.
async function runPriceAlerts() {
  if (Deno.env.get("MIAU_PRICE_ALERTS_ENABLED") !== "true" ||
      Deno.env.get("MIAU_ITAD_ENABLED") !== "true" ||
      Deno.env.get("MIAU_ITAD_APPROVED") !== "true") throw new Failure(503,"price_alerts_disabled");
  const claims = await db("rpc/miauboxd_price_claim","POST",{});
  if (!Array.isArray(claims) || claims.length > 2) throw new Failure(503,"price_queue_invalid");
  let checked = 0, notices = 0, failed = 0;
  for (const claim of claims) {
    try {
      const appId = String(claim.app_id);
      const target = catalogRoute("itad","/games/lookup/v1",{appid:appId,country:"BR"});
      const row = await publicData("itad",target,await hash(target.href),false,24*60*60*1000) as {
        source?:string;appId?:string;region?:string;checkedAt?:string;
        offer?:{currency?:string;currentRetail?:number;regularRetail?:number;discount?:number;expiry?:string|null}|null;
      };
      const offer = row?.offer;
      if (row?.source !== "itad" || row.appId !== appId || row.region !== "br" ||
          !offer || offer.currency !== "BRL" || !Number.isSafeInteger(offer.currentRetail) ||
          !Number.isSafeInteger(offer.regularRetail) || !Number.isInteger(offer.discount)) continue;
      const count = await db("rpc/miauboxd_price_observe","POST",{
        p_app_id: Number(appId), p_current: offer.currentRetail, p_regular: offer.regularRetail,
        p_cut: offer.discount, p_checked_at: row.checkedAt, p_expiry: offer.expiry ?? null,
      });
      checked++;
      if (Number.isSafeInteger(count) && count >= 0) notices += count;
    } catch (error) {
      failed++;
      // Do not hammer an unavailable or rate-limited provider.
      if (error instanceof Failure && [429,502,503].includes(error.status)) break;
    }
  }
  return reply(200,{claimed:claims.length,checked,notices,failed});
}

Deno.serve(async req => {
  if (req.headers.has("origin") && req.headers.get("origin") !== origin) return reply(403,{error:"origin"});
  if (req.method === "OPTIONS") return new Response(null,{status:204,headers:cors});
  const priceJob = req.headers.get("x-miau-job");
  if (priceJob === "price-alerts" || priceJob === "price-probe") {
    if (req.method !== "POST") return reply(403,{error:"admin_required"});
    const authorization = req.headers.get("authorization") ?? "";
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const probe = priceJob === "price-probe";
    try {
      // Scheduled jobs use only the dedicated credential, stored in Vault.
      const service = !probe && Boolean(serviceKey) && authorization === "Bearer " + serviceKey;
      const token = /^Bearer ([a-f0-9]{64})$/.exec(authorization)?.[1];
      if (!service && (!token || await db("rpc/miauboxd_price_job_authorize","POST",{p_token:token,p_probe:probe}) !== true))
        return reply(403,{error:"admin_required"});
      if (Deno.env.get("MIAU_CATALOG_ENABLED") !== "true") throw new Failure(503,"catalog_unavailable");
      if (probe) {
        // One fixed game, at most two upstream requests, no user data or notifications.
        const target = catalogRoute("itad","/games/lookup/v1",{appid:"1145360",country:"BR"});
        return reply(200,await publicData("itad",target,await hash(target.href),false));
      }
      return await runPriceAlerts();
    } catch (error) {
      return error instanceof Failure ? reply(error.status,{error:error.code},error.retryAfter) : reply(503,{error:"price_job_unavailable"});
    }
  }
  // Administrative, read-only configuration check. Never echo values or
  // make provider requests here. The service role credential is required
  // even if the guest endpoint is deployed without gateway JWT verification.
  if (req.method === "GET") {
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!serviceKey || req.headers.get("authorization") !== "Bearer " + serviceKey) {
      return reply(403,{error:"admin_required"});
    }
    const present = (name: string) => Boolean(Deno.env.get(name)?.trim());
    return new Response(JSON.stringify({
      tmdb:present("MIAU_TMDB_KEY"),
      omdb:present("MIAU_OMDB_KEY"),
      rawg:present("MIAU_RAWG_KEY"),
      igdb:present("MIAU_IGDB_CLIENT_ID") && present("MIAU_IGDB_CLIENT_SECRET"),
      itad:present("MIAU_ITAD_KEY"),
      itad_enabled:Deno.env.get("MIAU_ITAD_ENABLED")==="true" && Deno.env.get("MIAU_ITAD_APPROVED")==="true",
      ggdeals:present("MIAU_GGDEALS_KEY"),
      ggdeals_enabled:Deno.env.get("MIAU_GGDEALS_ENABLED")==="true",
      opencritic:present("MIAU_OPENCRITIC_KEY"),
      opencritic_enabled:Deno.env.get("MIAU_OPENCRITIC_ENABLED")==="true",
      enabled:Deno.env.get("MIAU_CATALOG_ENABLED")==="true",
      guests:Deno.env.get("MIAU_CATALOG_GUEST_ENABLED")==="true",
    }), {headers:{...cors,"Content-Type":"application/json"}});
  }
  if (req.method !== "POST") return reply(405,{error:"method"});
  if (Deno.env.get("MIAU_CATALOG_ENABLED") !== "true") return reply(503,{error:"catalog_unavailable"});
  try {
    const auth = req.headers.get("authorization");
    let userId: string | null = null;
    if (auth !== null) {
      if (!/^Bearer [^\s]+$/.test(auth)) throw new Failure(401,"invalid_session");
      const userResponse = await fetch(config("SUPABASE_URL")+"/auth/v1/user",{
        headers:{Authorization:auth,apikey:config("SUPABASE_ANON_KEY")},
        redirect:"error",signal:AbortSignal.timeout(8000),
      });
      if (!userResponse.ok) throw new Failure(401,"invalid_session");
      const user = await userResponse.json();
      if (typeof user.id !== "string" || !user.id || user.is_anonymous === true) throw new Failure(401,"invalid_session");
      if (!outsideViagensOAuth(auth,user.id)) throw new Failure(403,"app_not_allowed");
      userId = user.id;
    } else {
      // Guest use creates no Supabase account or session. This is a public,
      // metadata-only endpoint, never a way to access a user's library.
      if (Deno.env.get("MIAU_CATALOG_GUEST_ENABLED") !== "true") throw new Failure(401,"sign_in_required");
      // The publishable key identifies the project, not a trusted user.
      // Global quotas below, not this key or CORS, protect provider credits.
      if (!req.headers.get("apikey")) throw new Failure(401,"project_required");
    }
    if (Number(req.headers.get("content-length")) > 4096) throw new Failure(413,"request_size");
    const raw = await boundedText(req,4096,413,"request_size");
    let body, target;
    try {
      body = JSON.parse(raw);
      if (!body || typeof body.provider !== "string" || typeof body.path !== "string" ||
          !body.params || typeof body.params !== "object" || Array.isArray(body.params) ||
          Object.keys(body).some(k => !["provider","path","params"].includes(k))) throw new Error("shape");
      if (body.path !== "/manga/verify") target = catalogRoute(body.provider,body.path,body.params);
    } catch (_) { throw new Failure(400,"invalid_catalog_request"); }
    if (body.path === "/manga/verify") {
      const {provider,id}=mangaVerifyRequest(body);
      if(userId===null)throw new Failure(401,"invalid_session");
      return reply(200,await verifiedManga(provider,id,userId,auth));
    }
    // Cached results still count toward the global per-minute request cap,
    // but not the daily visitor upstream allowance.
    if (userId === null) {
      await reserve("guest-burst:"+minuteBucket(),15,"guest_burst_quota",60);
    } else {
      await reserve("user:"+await hash(userId),150);
    }
    if ((body.provider === "opencritic" || body.provider === "itad") && userId === null) throw new Failure(403,"sign_in_required");
    if (!target) throw new Failure(400,"invalid_catalog_request");
    const data = await publicData(body.provider as Provider,target,await hash((body.provider === "opencritic" ? "oc-v1:" : body.provider === "igdb" && target.pathname === "/v4/games" && (target.searchParams.has("id") || target.searchParams.get("metadata") === "1") ? "igdb-meta-v2:" : "")+target.href),userId === null);
    return reply(200,data);
  } catch (error) {
    // Never expose an upstream URL, query, token or secret through logs/errors.
    if(error instanceof MangaVerifyError)return reply(error.status,{error:error.code},error.status===429?60:undefined);
    return error instanceof Failure ? reply(error.status,{error:error.code},error.retryAfter) : reply(503,{error:"catalog_unavailable"});
  }
});
