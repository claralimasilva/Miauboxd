import { catalogRoute, type Provider } from "./routes.ts";

const origin = "https://claralimasilva.github.io";
const limits: Record<Provider, number> = {tmdb: 4000, omdb: 800, rawg: 550};
const names: Record<Provider, string> = {tmdb:"MIAU_TMDB_KEY", omdb:"MIAU_OMDB_KEY", rawg:"MIAU_RAWG_KEY"};
const pending = new Map<string, Promise<unknown>>();
const burstLimits: Record<Provider, number> = {tmdb: 45, omdb: 12, rawg: 10};
const minuteBucket = () => new Date().toISOString().slice(0,16);
const cors = {
  "Access-Control-Allow-Origin": origin,
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Expose-Headers": "X-Miau-Public-Catalog",
  "Vary": "Origin",
  "Cache-Control": "no-store",
};
class Failure extends Error {
  constructor(public status: number, public code: string) { super(code); }
}
function reply(status: number, body: unknown) {
  return new Response(JSON.stringify(body), {status, headers:{...cors,"Content-Type":"application/json",...(status === 200 ? {"X-Miau-Public-Catalog":"1"} : {})}});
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
      ...(path === "miau_catalog_cache" && method === "POST" ? {Prefer:"resolution=merge-duplicates,return=minimal"} : {})},
    body:body === undefined ? undefined : JSON.stringify(body),
    redirect:"error", signal:AbortSignal.timeout(8000),
  });
  if (!result.ok) throw new Failure(503,"catalog_unavailable");
  const raw = await result.text();
  return raw ? JSON.parse(raw) : null;
}
async function reserve(scope: string, limit: number) {
  if (await db("rpc/miau_catalog_reserve","POST",{p_scope:scope,p_limit:limit}) !== true) {
    throw new Failure(429,"catalog_quota");
  }
}
async function publicData(provider: Provider, target: URL, cacheKey: string, guest: boolean): Promise<unknown> {
  const cached = await db("miau_catalog_cache?select=payload&cache_key=eq."+cacheKey+
    "&expires_at=gt."+encodeURIComponent(new Date().toISOString())+"&limit=1");
  if (Array.isArray(cached) && cached.length) return cached[0].payload;
  const active = pending.get(cacheKey);
  if (active) return active;
  const task = (async () => {
    const secret = config(names[provider]);
    await reserve('burst:'+provider+':'+minuteBucket(), burstLimits[provider]);
    if (guest) await reserve('guest-provider:'+provider, Math.floor(limits[provider] / 10));
    await reserve("provider:"+provider, limits[provider]);
    const upstream = new URL(target);
    upstream.searchParams.set(provider === "tmdb" ? "api_key" : provider === "omdb" ? "apikey" : "key",secret);
    const response = await fetch(upstream, {redirect:"error",signal:AbortSignal.timeout(12000)});
    if (!response.ok) throw new Failure(response.status===429?429:502,"provider_unavailable");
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
    if (!data || typeof data !== "object" || Array.isArray(data)) throw new Failure(502,"provider_invalid");
    // RAWG's pagination links may include the actual upstream API key.
    delete data.next;
    delete data.previous;
    if (provider === "omdb" && data.Response === "False" && data.Error !== "Movie not found!") {
      throw new Failure(502,"provider_unavailable");
    }
    const serialized = JSON.stringify(data);
    if (serialized.includes(secret) || serialized.includes(encodeURIComponent(secret))) {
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

Deno.serve(async req => {
  if (req.headers.has("origin") && req.headers.get("origin") !== origin) return reply(403,{error:"origin"});
  if (req.method === "OPTIONS") return new Response(null,{status:204,headers:cors});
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
    const raw = await req.text();
    if (raw.length > 4096) throw new Failure(413,"request_size");
    let body, target;
    try {
      body = JSON.parse(raw);
      if (!body || typeof body.provider !== "string" || typeof body.path !== "string" ||
          !body.params || typeof body.params !== "object" || Array.isArray(body.params) ||
          Object.keys(body).some(k => !["provider","path","params"].includes(k))) throw new Error("shape");
      target = catalogRoute(body.provider,body.path,body.params);
    } catch (_) { throw new Failure(400,"invalid_catalog_request"); }
    // Global guest budget intentionally cannot be bypassed by changing an
    // installation ID, IP or browser. Cache hits also have a request cap.
    if (userId === null) {
      await reserve("guest-burst:"+minuteBucket(), 15);
      await reserve("guest:all", 500);
    } else {
      await reserve("user:"+await hash(userId),150);
    }
    const data = await publicData(body.provider as Provider,target,await hash(target.href),userId === null);
    return reply(200,data);
  } catch (error) {
    // Never expose an upstream URL, query, token or secret through logs/errors.
    return error instanceof Failure ? reply(error.status,{error:error.code}) : reply(503,{error:"catalog_unavailable"});
  }
});
