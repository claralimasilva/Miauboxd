import { S3Client, GetObjectCommand, HeadObjectCommand, PutObjectCommand } from "@aws-sdk/client-s3";
import { createPresignedPost } from "@aws-sdk/s3-presigned-post";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";
import { validateEpub } from "./epub_validator.ts";
import { MAX_BYTES, type EstantePorts } from "./routes.ts";

const stage = /^staging\/[0-9a-f-]{36}$/;
const ready = /^ready\/[0-9a-f-]{36}$/;
const digest = async (value:string) => [...new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(value)))]
  .map(x=>x.toString(16).padStart(2,"0")).join("");
const mime="application/epub+zip";

export function createS3Adapter(config:{
  bucket:string; client:S3Client; uploadOrigin:string; downloadOrigin:string;
  postSigner?: typeof createPresignedPost; getSigner?:typeof getSignedUrl;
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
           contentType!==mime||!Number.isSafeInteger(ttl)||ttl<1||ttl>300) throw Error("Invalid POST scope");
      const result=await (config.postSigner??createPresignedPost)(config.client,{
        Bucket,Key,Expires:ttl,Fields:{"Content-Type":mime},
        Conditions:[["content-length-range",bytes,bytes],["eq","$Content-Type",mime],["eq","$key",Key]],
      });
      secure(result.url,config.uploadOrigin);
      return result;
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
        await config.client.send(new PutObjectCommand({
          Bucket,Key:target,Body:body,ContentLength:body.length,ContentType:mime,
          IfNoneMatch:"*",Metadata:{"staging-version-digest":verified},
        }));
      } catch(error) {
        const status=(error as {$metadata?:{httpStatusCode?:number}}).$metadata?.httpStatusCode;
        if(status!==412) throw error;
        const existing=await config.client.send(new HeadObjectCommand({Bucket,Key:target}));
        if(existing.ContentLength!==body.length || existing.Metadata?.["staging-version-digest"]!==verified)
          throw Error("Unexpected ready object");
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
