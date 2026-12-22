import assert from "node:assert/strict";
import { ZipWriter, Uint8ArrayWriter, TextReader } from "@zip.js/zip.js";
import { S3Client, HeadObjectCommand, GetObjectCommand, PutObjectCommand, DeleteObjectCommand } from "@aws-sdk/client-s3";
import {validateEpub} from "./epub_validator.ts";
import {createS3Adapter,createReadyVersionCleaner} from "./s3_adapter.ts";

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
    : { ContentLength:good.length, Metadata:put.Metadata, VersionId:"ready-version" };
  if(command instanceof GetObjectCommand) {
    assert.equal(x.VersionId,version);
    return { VersionId:version, ContentLength:good.length, Body:{
      transformToWebStream:()=>new Blob([good]).stream(),
    }};
  }
  if(command instanceof PutObjectCommand) {
    if(put) throw {$metadata:{httpStatusCode:412}};
    put=x;
    return { VersionId:"ready-version" };
  }
}};
const s3=createS3Adapter({bucket:"fake-private",client:fake,
  uploadOrigin:"https://s3.example",downloadOrigin:"https://s3.example",
  putSigner:async(_c,command,options)=>{
    assert.ok(command instanceof PutObjectCommand);
    assert.deepEqual(command.input,{Bucket:"fake-private",Key:staging,ContentLength:good.length,
      ContentType:"application/epub+zip",IfNoneMatch:"*"});
    assert.equal(options.expiresIn,300);
    assert.deepEqual([...options.signableHeaders],["content-length","content-type","if-none-match"]);
    return "https://s3.example/"+staging+"?X-Amz-SignedHeaders=content-length%3Bcontent-type%3Bhost%3Bif-none-match";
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
assert.equal(await s3.promote(staging,fingerprint,ready),"ready-version");
assert.equal(put.IfNoneMatch,"*");
assert.equal(put.Key,ready+"/"+fingerprint);
await s3.promote(staging,fingerprint,ready);
await assert.rejects(()=>s3.signDownload(staging,60),/Invalid GET scope/);
assert.equal(await s3.signDownload(put.Key,60),"https://s3.example/signed");
const official=new S3Client({region:"us-east-1",requestChecksumCalculation:"WHEN_REQUIRED",
  credentials:{accessKeyId:"TESTONLY",secretAccessKey:"test-only-not-a-real-secret"}});
const signed=createS3Adapter({bucket:"fake-private",client:official,
  uploadOrigin:"https://fake-private.s3.us-east-1.amazonaws.com",
  downloadOrigin:"https://fake-private.s3.us-east-1.amazonaws.com"});
const realPut=await signed.signUpload(staging,good.length,"application/epub+zip",300);
const target=new URL(realPut.url);
assert.equal(realPut.method,"PUT");
assert.equal(target.pathname,"/"+staging);
assert.equal(target.searchParams.get("X-Amz-SignedHeaders"),"content-length;content-type;host;if-none-match");
assert.equal(target.searchParams.get("X-Amz-Expires"),"300");
const longer=await signed.signUpload(staging,good.length+1,"application/epub+zip",300);
assert.notEqual(new URL(longer.url).searchParams.get("X-Amz-Signature"),target.searchParams.get("X-Amz-Signature"));
await assert.rejects(()=>signed.signUpload(staging,33554433,"application/epub+zip",300),/Invalid PUT scope/);
assert.equal(new URL(await signed.signDownload(put.Key,60)).searchParams.get("X-Amz-Expires"),"60");
official.destroy();
const deletes=[];
const cleaner=createReadyVersionCleaner("fake-private",{send:async(cmd)=>{
  assert.ok(cmd instanceof DeleteObjectCommand);
  deletes.push(cmd.input);
  if(deletes.length>1) throw {name:"NoSuchVersion"};
}});
await assert.rejects(()=>cleaner.deleteExact(staging,"version-one"),/Explicit ready/);
await assert.rejects(()=>cleaner.deleteExact(put.Key,"null"),/Explicit ready/);
await cleaner.deleteExact(put.Key,"ready-version");
await cleaner.deleteExact(put.Key,"ready-version");
assert.deepEqual(deletes,[0,1].map(()=>({Bucket:"fake-private",Key:put.Key,VersionId:"ready-version"})));
console.log("Bounded EPUB, fake versioned S3, and official offline conditional presigned PUT fixtures passed");
