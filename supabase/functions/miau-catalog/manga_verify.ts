// Provider-verified public manga metadata for the native monitoring flow.
// Never expose provider URLs, credentials, private source metadata or raw responses.
export type MangaProvider = "anilist" | "mal" | "kitsu";
export type MangaVerification = {provider:MangaProvider;id:string;title:string;author:string;artist:string;synopsis:string;genres:string[]};
export class MangaVerifyError extends Error {
  constructor(public status:number,public code:string) { super(code); }
}
const invalid = () => new MangaVerifyError(502,"provider_invalid");
function object(value:unknown):Record<string,unknown> {
  if (!value || typeof value!=="object" || Array.isArray(value)) throw invalid();
  return value as Record<string,unknown>;
}
function exactKeys(o:Record<string,unknown>,keys:string[]) {
  return Object.keys(o).length===keys.length && keys.every(k=>Object.hasOwn(o,k));
}
export function mangaVerifyRequest(body:unknown):{provider:MangaProvider;id:string} {
  try {
    const row=object(body);
    if (!exactKeys(row,["provider","path","params"]) || row.path!=="/manga/verify" ||
        !["anilist","mal","kitsu"].includes(String(row.provider)) || typeof row.provider!=="string") throw invalid();
    const params=object(row.params);
    if (!exactKeys(params,["id"]) || typeof params.id!=="string" || !/^[1-9][0-9]{0,9}$/.test(params.id)||String(Number(params.id))!==params.id) throw invalid();
    return {provider:row.provider as MangaProvider,id:params.id};
  } catch { throw new MangaVerifyError(400,"invalid_catalog_request"); }
}
const forbidden=/[\p{Cc}\p{Cs}\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/u;
// Plain text only. Do not parse/render upstream HTML, and never keep control/bidi characters.
// Newlines are converted to spaces before control checks; unknown HTML markup is removed.
function plain(value:unknown,max:number,required=false):string {
  if (value===null || value===undefined) {
    if (required) throw invalid();
    return "";
  }
  if (typeof value!=="string" || value.length>64000) throw invalid();
  let clean=value.replace(/\r\n|\r|\n|\t/g," ");
  if (forbidden.test(clean)) throw invalid();
  clean=clean.replace(/<[^<>]*>/g," ").replace(/[<>]/g," ").replace(/&(?:nbsp|#160);/gi," ")
    .replace(/&amp;/gi,"&").replace(/&quot;/gi,'"').replace(/&#39;|&apos;/gi,"'")
    .normalize("NFC").replace(/\s+/gu," ").trim();
  if (forbidden.test(clean)) throw invalid();
  clean=clean.replace(/\b(?:https?:\/\/|www\.)[^\s]+/giu," ").replace(/\s+/gu," ").trim();
  clean=Array.from(clean).slice(0,max).join("").trim();
  if (required && !clean) throw invalid();
  return clean;
}
function chooseTitle(values:unknown[]):string {
  for(const value of values) {
    const title=plain(value,160);
    if(title) return title;
  }
  throw invalid();
}
function names(values:unknown[],max:number):string[] {
  const result:string[]=[];
  for(const row of values.slice(0,40)) {
    const name=plain(row,max);
    if(name && !result.includes(name)) result.push(name);
  }
  return result;
}
function array(value:unknown):unknown[] {
  if(value===null || value===undefined)return [];
  if(!Array.isArray(value)||value.length>400)throw invalid();
  return value;
}
function joinNames(values:unknown[]):string {return plain(names(values,160).slice(0,3).join(", "),160)}
function sameId(value:unknown,id:string) {
  return (typeof value==="number" && Number.isSafeInteger(value) && String(value)===id) ||
    (typeof value==="string" && value===id);
}
const mangaTypes = new Set(["manga","manhwa","manhua","one-shot","oneshot","doujinshi","doujin","oel","webtoon"]);
export function parseManga(provider:MangaProvider,id:string,raw:unknown):MangaVerification {
  const base=object(raw);
  let title:string,author="",artist="",synopsis="",genres:string[]=[];
  if (provider==="anilist") {
    if (base.errors!==undefined) throw invalid();
    const media=object(object(base.data).Media);
    if (!sameId(media.id,id) || media.type!=="MANGA" || media.isAdult!==false ||
        !["MANGA","ONE_SHOT"].includes(String(media.format))) throw invalid();
    const titles=object(media.title);
    title=chooseTitle([titles.english,titles.romaji,titles.native]);
    synopsis=plain(media.description,2400);
    genres=names(array(media.genres),60).slice(0,12);
    const staff=media.staff==null ? [] : array(object(media.staff).edges);
    const authors:unknown[]=[],artists:unknown[]=[];
    for(const rawEdge of staff.slice(0,20)) {
      const edge=object(rawEdge); const role=plain(edge.role,100).toLowerCase();
      const name=object(object(edge.node).name).full;
      if(/story|author|writer/.test(role)) authors.push(name);
      if(/art|illustrat/.test(role))artists.push(name);
    }
    author=joinNames(authors);artist=joinNames(artists);
  } else if (provider==="mal") {
    const row=object(base.data);
    if(!sameId(row.mal_id,id) || !mangaTypes.has(String(row.type).toLowerCase()))throw invalid();
    // The exact manga endpoint and MAL ID are authoritative; never copy the upstream URL.
    // Explicitly adult labels are not accepted.
    if(array(row.explicit_genres).length>0)throw invalid();
    title=chooseTitle([row.title,row.title_english,row.title_japanese]);
    synopsis=plain(row.synopsis,2400);
    author=joinNames(array(row.authors).map(a=>object(a).name));
    genres=names(array(row.genres).map(g=>object(g).name),60).slice(0,12);
  } else {
    const row=object(base.data);
    if(!sameId(row.id,id)||row.type!=="manga")throw invalid();
    const a=object(row.attributes);
    if(a.nsfw!==false || !mangaTypes.has(String(a.subtype).toLowerCase()))throw invalid();
    const t=a.titles==null ? {} : object(a.titles);
    title=chooseTitle([a.canonicalTitle,t.en,t.en_jp,t.ja_jp]);
    synopsis=plain(a.synopsis??a.description,2400);
    // Kitsu detail does not include verified staff/genres without additional calls.
  }
  return {provider,id,title,author,artist,synopsis,genres};
}
// Cache rows are written solely by the verifier, still validate exact schema and
// canonical values before returning cached metadata to an authenticated caller.
export function cachedManga(provider:MangaProvider,id:string,payload:unknown):MangaVerification|null {
  try {
    const r=object(payload);
    if(!exactKeys(r,["provider","id","title","author","artist","synopsis","genres"])||
       r.provider!==provider||r.id!==id) return null;
    if (typeof r.title!=="string" || typeof r.author!=="string" || typeof r.artist!=="string" ||
        typeof r.synopsis!=="string" || !Array.isArray(r.genres) || r.genres.length>12 ||
        r.genres.some(g=>typeof g!=="string")) return null;
    const checked={provider,id,title:plain(r.title,160,true),author:plain(r.author,160),
      artist:plain(r.artist,160),synopsis:plain(r.synopsis,2400),genres:names(r.genres,60)};
    if (checked.title!==r.title||checked.author!==r.author||checked.artist!==r.artist||
        checked.synopsis!==r.synopsis||JSON.stringify(checked.genres)!==JSON.stringify(r.genres))return null;
    return checked;
  } catch {return null;}
}
export async function boundedText(response:Response|Request,limit:number,status:number,code:string):Promise<string> {
  const length=Number(response.headers.get("content-length")??"0");
  if(!Number.isFinite(length)||length<0||length>limit)throw new MangaVerifyError(status,code);
  const reader=response.body?.getReader(); if(!reader)throw new MangaVerifyError(status,code);
  const decoder=new TextDecoder("utf-8",{fatal:true});let bytes=0,raw="";
  try {
    while(true){const {done,value}=await reader.read();if(done)break;bytes+=value.byteLength;
      if(bytes>limit){await reader.cancel();throw new MangaVerifyError(status,code);}
      raw+=decoder.decode(value,{stream:true});
    }
    return raw+decoder.decode();
  }catch(error){if(error instanceof MangaVerifyError)throw error;throw new MangaVerifyError(status,code);}
}
const ANILIST_QUERY="query($id:Int){Media(id:$id,type:MANGA){id type format isAdult title{romaji english native} description genres staff(perPage:20,sort:RELEVANCE){edges{role node{name{full}}}}}}";
export async function fetchVerifiedManga(provider:MangaProvider,id:string,fetcher:typeof fetch=fetch):Promise<MangaVerification> {
  if(!["anilist","mal","kitsu"].includes(provider)||!(/^[1-9][0-9]{0,9}$/).test(id)||String(Number(id))!==id)throw new MangaVerifyError(400,"invalid_catalog_request");
  // An AniList GraphQL Int is signed 32-bit; other provider IDs fit safely in JS.
  if(provider==="anilist"&&Number(id)>2147483647)throw new MangaVerifyError(503,"catalog_unavailable");
  const target=provider==="anilist"?"https://graphql.anilist.co/":
    provider==="mal"?"https://api.tenrai.org/v1/manga/"+id:
      "https://kitsu.io/api/edge/manga/"+id;
  let upstream:Response;
  try{
    upstream=await fetcher(target,{
      method:provider==="anilist"?"POST":"GET",redirect:"error",signal:AbortSignal.timeout(12000),
      headers:provider==="anilist"?{"Accept":"application/json","Content-Type":"application/json"}:{"Accept":"application/json"},
      ...(provider==="anilist"?{body:JSON.stringify({query:ANILIST_QUERY,variables:{id:Number(id)}})}:{})
    });
  }catch{throw new MangaVerifyError(503,"catalog_unavailable");}
  if (!upstream.ok) throw new MangaVerifyError(upstream.status===429?429:503,"catalog_unavailable");
  let data:unknown;
  try{data=JSON.parse(await boundedText(upstream,350000,502,"provider_invalid"))}
  catch(error){if(error instanceof MangaVerifyError)throw error;throw invalid();}
  return parseManga(provider,id,data);
}
