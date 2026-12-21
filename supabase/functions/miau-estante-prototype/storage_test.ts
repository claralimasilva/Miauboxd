import assert from "node:assert/strict";
import { ZipWriter, Uint8ArrayWriter, TextReader } from "@zip.js/zip.js";
import { S3Client, HeadObjectCommand, GetObjectCommand, PutObjectCommand } from "@aws-sdk/client-s3";
import {validateEpub} from "./epub_validator.ts";
import {createS3Adapter} from "./s3_adapter.ts";

const container='<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>';
async function book(extras=[],options={}) {
  const output=new Uint8ArrayWriter();
  const zip=new ZipWriter(output,{useWebWorkers:false,dataDescriptor:false});
  await zip.add("mimetype",new TextReader(options.mime??"application/epub+zip"),{
    level:0,dataDescriptor:false,useUnicodeFileNames:false,extendedTimestamp:false,
  });
  await zip.add("META-INF/container.xml",new TextReader(options.container??container));
  await zip.add("OPS/book.opf",new TextReader('<package><manifest/></package>'));
  await zip.add("OPS/page.xhtml",new TextReader(options.page??'<html><body>Livro</body></html>'));
  for(const [k,v] of extras) await zip.add(k,new TextReader(v));
  return await zip.close();
}
const good=await book();
assert.equal(await validateEpub(good),true);
assert.equal(await validateEpub(new Uint8Array(58)),false);
assert.equal(await validateEpub(good.subarray(0,good.length-10)),false);
assert.equal(await validateEpub(await book([], {mime:"bad"})),false);
assert.equal(await validateEpub(await book([], {container:container.replace("OPS/book.opf","missing.opf")})),false);
assert.equal(await validateEpub(await book([], {page:'<html><script>bad</script></html>'})),false);
assert.equal(await validateEpub(await book([["OPS/code.js","x"]])),false);
assert.equal(await validateEpub(await book([["payload.zip","x"]])),false);
assert.equal(await validateEpub(await book([["OPS/PAGE.xhtml","duplicate"]])),false);
assert.equal(await validateEpub(await book([["OPS/big.xhtml","x".repeat(2097153)]])),false);

let version="version-one";
let put;
const id="10000000-0000-0000-0000-000000000001", staging="staging/"+id, ready="ready/"+id;
const fake={send:async(command)=>{
  const x=command.input;
  if(command instanceof HeadObjectCommand) return x.Key===staging
    ? { VersionId:version, ContentLength:good.length, ContentType:"application/epub+zip" }
    : { ContentLength:good.length, Metadata:put.Metadata };
  if(command instanceof GetObjectCommand) {
    assert.equal(x.VersionId,version);
    return { VersionId:version, ContentLength:good.length, Body:{
      transformToWebStream:()=>new Blob([good]).stream(),
    }};
  }
  if(command instanceof PutObjectCommand) {
    if(put) throw {$metadata:{httpStatusCode:412}};
    put=x;
  }
}};
const s3=createS3Adapter({bucket:"fake-private",client:fake,
  uploadOrigin:"https://s3.example",downloadOrigin:"https://s3.example",
  postSigner:async(_c,o)=>{
    assert.deepEqual(o.Conditions,[["content-length-range",good.length,good.length],
      ["eq","$Content-Type","application/epub+zip"],["eq","$key",staging]]);
    return {url:"https://s3.example/",fields:{key:o.Key}};
  },
  getSigner:async(_c,cmd,options)=>{
    assert.equal(cmd.input.Key,put.Key);
    assert.equal(options.expiresIn,60);
    return "https://s3.example/signed";
  },
});
await s3.signUpload(staging,good.length,"application/epub+zip",300);
const fingerprint=await s3.verifyEpub(staging,good.length);
assert.match(fingerprint,/^[a-f0-9]{64}$/);
assert.equal(await s3.verifyEpub(staging,good.length+1),null);
version="version-two";
await assert.rejects(()=>s3.promote(staging,fingerprint,ready),/Staging changed/);
version="version-one";
await s3.promote(staging,fingerprint,ready);
assert.equal(put.IfNoneMatch,"*");
assert.equal(put.Key,ready+"/"+fingerprint);
await s3.promote(staging,fingerprint,ready);
await assert.rejects(()=>s3.signDownload(staging,60),/Invalid GET scope/);
assert.equal(await s3.signDownload(put.Key,60),"https://s3.example/signed");
const official=new S3Client({region:"us-east-1",credentials:{accessKeyId:"TESTONLY",secretAccessKey:"test-only-not-a-real-secret"}});
const signed=createS3Adapter({bucket:"fake-private",client:official,
  uploadOrigin:"https://fake-private.s3.us-east-1.amazonaws.com",
  downloadOrigin:"https://fake-private.s3.us-east-1.amazonaws.com"});
const realPost=await signed.signUpload(staging,good.length,"application/epub+zip",300);
const policy=JSON.parse(Buffer.from(realPost.fields.Policy,"base64").toString());
assert.ok(policy.conditions.some(c=>Array.isArray(c)&&c[0]==="content-length-range"&&c[1]===good.length&&c[2]===good.length));
assert.equal(new URL(await signed.signDownload(put.Key,60)).searchParams.get("X-Amz-Expires"),"60");
official.destroy();
console.log("Bounded EPUB, fake versioned S3, and official offline signed policy fixtures passed");
