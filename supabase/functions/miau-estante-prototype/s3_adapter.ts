import { S3Client, DeleteObjectCommand, GetObjectCommand, HeadObjectCommand, PutObjectCommand } from "@aws-sdk/client-s3";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";
import { validateEpub } from "./epub_validator.ts";
import { MAX_BYTES, type EstantePorts } from "./routes.ts";
import type { CleanupPorts } from "./cleanup.ts";
import { isStorageVersion, sealMime, type StageCurrent, type StagingCleanupPorts } from "./staging_cleanup.ts";

const exactReady = /^ready\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\/[0-9a-f]{64}$/;

const stage = /^staging\/[0-9a-f-]{36}$/;
const ready = /^ready\/[0-9a-f-]{36}$/;
const digest = async (value:string) => [...new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(value)))]
  .map(x=>x.toString(16).padStart(2,"0")).join("");
const mime="application/epub+zip";

export function createS3Adapter(config:{
  bucket:string; client:S3Client; uploadOrigin:string; downloadOrigin:string;
  putSigner?:typeof getSignedUrl; getSigner?:typeof getSignedUrl;
}):Pick<EstantePorts,"signUpload"|"verifyEpub"|"promote"|"signDownload"> {
  const Bucket=config.bucket;
  if(!/^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$/.test(Bucket)) throw Error("Bucket configuration");
  function secure(value:string,origin:string) {
    const url=new URL(value);
    if(url.protocol!=="https:" || url.origin!==origin || url.username || url.password || url.hash)
      throw Error("Unexpected S3 origin");
    return value;
  }
  async function head(Key:string) {
    if(!stage.test(Key)) throw Error("Unexpected staging key");
    const result=await config.client.send(new HeadObjectCommand({Bucket,Key})).catch(error=>{
      if ((error as {$metadata?:{httpStatusCode?:number}}).$metadata?.httpStatusCode===404) return null;
      throw error;
    });
    if(!result) return null;
    if(!result.VersionId || result.VersionId==="null" || result.ContentType!==mime ||
       !Number.isSafeInteger(result.ContentLength) || result.ContentLength!<1 ||
       result.ContentLength!>MAX_BYTES) return null;
    return {version:result.VersionId,bytes:result.ContentLength!};
  }
  async function read(Key:string,VersionId:string,bytes:number) {
    const item=await config.client.send(new GetObjectCommand({Bucket,Key,VersionId}));
    if(item.VersionId!==VersionId || item.ContentLength!==bytes || !item.Body)
      throw Error("Version or length mismatch");
    const reader=item.Body.transformToWebStream().getReader();
    const output=new Uint8Array(bytes);
    let offset=0;
    try {
      while(true) {
        const {value,done}=await reader.read();
        if(done) break;
        if(!value || offset+value.length>bytes) throw Error("Object limit");
        output.set(value,offset);
        offset+=value.length;
      }
    } finally { await reader.cancel().catch(()=>{}); }
    if(offset!==bytes) throw Error("Truncated object");
    return output;
  }
  return {
    async signUpload(Key,bytes,contentType,ttl) {
      if(!stage.test(Key)||!Number.isSafeInteger(bytes)||bytes<1||bytes>MAX_BYTES||
           contentType!==mime||!Number.isSafeInteger(ttl)||ttl<1||ttl>300) throw Error("Invalid PUT scope");
      const url=secure(await (config.putSigner??getSignedUrl)(config.client,
        new PutObjectCommand({Bucket,Key,ContentLength:bytes,ContentType:mime,IfNoneMatch:"*"}),
        {expiresIn:ttl,signableHeaders:new Set(["content-length","content-type","if-none-match"])}),
        config.uploadOrigin);
      const target=new URL(url);
      if (target.pathname!=="/"+Key ||
          target.searchParams.get("X-Amz-SignedHeaders")!=="content-length;content-type;host;if-none-match")
        throw Error("Staging requires exact signed headers and key");
      return {method:"PUT",url};
    },
    async verifyEpub(Key,bytes) {
      const result=await head(Key);
      if(!result || result.bytes!==bytes) return null;
      return await validateEpub(await read(Key,result.version,bytes)) ? await digest(result.version) : null;
    },
    async promote(Key,verified,readyKey) {
      if(!ready.test(readyKey)||!readyKey.endsWith(Key.slice("staging/".length))||
          !/^[0-9a-f]{64}$/.test(verified)) throw Error("Invalid promotion target");
      const result=await head(Key);
      if(!result || await digest(result.version)!==verified) throw Error("Staging changed");
      const body=await read(Key,result.version,result.bytes);
      if(!await validateEpub(body)) throw Error("EPUB validation failed");
      const target=readyKey+"/"+verified;
      try {
        const written=await config.client.send(new PutObjectCommand({
          Bucket,Key:target,Body:body,ContentLength:body.length,ContentType:mime,
          IfNoneMatch:"*",Metadata:{"staging-version-digest":verified},
        }));
        if(!written.VersionId || written.VersionId==="null") throw Error("Ready VersionId missing");
        return written.VersionId;
      } catch(error) {
        const status=(error as {$metadata?:{httpStatusCode?:number}}).$metadata?.httpStatusCode;
        if(status!==412) throw error;
        const existing=await config.client.send(new HeadObjectCommand({Bucket,Key:target}));
        if(existing.ContentLength!==body.length || existing.Metadata?.["staging-version-digest"]!==verified ||
          !existing.VersionId || existing.VersionId==="null") throw Error("Unexpected ready object");
        return existing.VersionId;
      }
    },
    async signDownload(Key,ttl) {
      if(!/^ready\/[0-9a-f-]{36}\/[0-9a-f]{64}$/.test(Key)||!Number.isSafeInteger(ttl)||ttl<1||ttl>60)
        throw Error("Invalid GET scope");
      return secure(await (config.getSigner??getSignedUrl)(config.client,
        new GetObjectCommand({Bucket,Key,ResponseContentType:mime,ResponseContentDisposition:'attachment; filename="ebook.epub"'}),
        {expiresIn:ttl}),config.downloadOrigin);
    },
  };
}

/** Scheduler-only credentials must grant DeleteObjectVersion, never writes or unversioned delete. */
export function createReadyVersionCleaner(
  bucket: string, client: S3Client,
): Pick<CleanupPorts, "deleteExact"> {
  if (!/^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$/.test(bucket)) throw Error("Bucket configuration");
  return {
    async deleteExact(Key, VersionId) {
      if (!exactReady.test(Key) || !VersionId || VersionId==="null" || VersionId.length>1024)
        throw Error("Explicit ready storage version required");
      try {
        await client.send(new DeleteObjectCommand({Bucket:bucket, Key, VersionId}));
      } catch (e) {
        if ((e as {name?: string}).name !== "NoSuchVersion") throw e;
      }
    },
  };
}

/** Limited to one exact staging key. Current seals are deliberately not removable. */
export function createStagingSealStore(
  Bucket: string, client:S3Client,
): Pick<StagingCleanupPorts, "sealAbsent"|"sealPayload"|"inspect"|"deletePrior"> {
  if (!/^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$/.test(Bucket)) throw Error("Bucket configuration");
  const stageKey=/^staging\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
  const validEtag=(e:unknown): e is string => typeof e==="string" && /^"[0-9a-f]{32}(?:-[0-9]+)?"$/.test(e);
  function checked(Key:string) {
    if (!stageKey.test(Key)) throw Error("Expected exact staging key");
    return Key;
  }
  async function inspect(Key:string):Promise<StageCurrent> {
    const item=await client.send(new HeadObjectCommand({Bucket,Key:checked(Key)}));
    if(!isStorageVersion(item.VersionId)) throw Error("Staging version unavailable");
    if(item.ContentLength===0 && item.ContentType===sealMime && item.Metadata?.["miau-seal"]==="1")
      return {kind:"seal", version:item.VersionId};
    if(item.ContentType===mime && Number.isSafeInteger(item.ContentLength) &&
       item.ContentLength!>0 && item.ContentLength!<=MAX_BYTES && validEtag(item.ETag))
      return {kind:"payload",version:item.VersionId,etag:item.ETag,bytes:item.ContentLength!};
    throw Error("Unrecognized staging version");
  }
  async function putSeal(Key:string,ETag?:string) {
    if(ETag!==undefined && !validEtag(ETag)) throw Error("Invalid staging precondition");
    try {
      const result=await client.send(new PutObjectCommand({Bucket,Key:checked(Key),
        ContentLength:0,Body:new Uint8Array(),ContentType:sealMime,Metadata:{"miau-seal":"1"},
        ...(ETag===undefined?{IfNoneMatch:"*"}:{IfMatch:ETag}),
      }));
      if(!isStorageVersion(result.VersionId)) throw Error("Staging seal VersionId missing");
    } catch(e) {
      if((e as {$metadata?:{httpStatusCode?:number}}).$metadata?.httpStatusCode!==412) throw e;
      // A concurrent writer won; the caller must now inspect exact current version.
    }
  }
  return {
    sealAbsent: (key)=>putSeal(key),
    sealPayload: (key,etag)=>putSeal(key,etag),
    inspect,
    async deletePrior(Key, VersionId, sealVersion) {
      if(!isStorageVersion(VersionId) || !isStorageVersion(sealVersion) || VersionId===sealVersion)
        throw Error("Cannot delete current staging seal");
      const current=await inspect(Key);
      if(current.kind!=="seal" || current.version!==sealVersion) throw Error("Staging seal no longer current");
      try {
        await client.send(new DeleteObjectCommand({Bucket,Key,VersionId}));
      } catch(e) {
        if((e as {name?:string}).name!=="NoSuchVersion") throw e;
      }
    },
  };
}
