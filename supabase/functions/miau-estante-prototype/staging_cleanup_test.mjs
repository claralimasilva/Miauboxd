import assert from "node:assert/strict";
import { HeadObjectCommand, PutObjectCommand, DeleteObjectCommand } from "@aws-sdk/client-s3";
import { createStagingSealStore } from "./s3_adapter.ts";
import { reconcileEstanteStaging, sealMime, stageGraceMs } from "./staging_cleanup.ts";

const id="10000000-0000-0000-0000-000000000001", key="staging/"+id;
const until=1760000000000, dataTime=until+stageGraceMs;
const epub="application/epub+zip", etag='"'+"a".repeat(32)+'"';
const conflict=()=>Object.assign(Error("conditional write"),{$metadata:{httpStatusCode:412}});
function fixture({lateWins=false,deleteFails=false,changeSeal=false,crashAfterSeal=false,bytes=7,sealV=null}={}) {
  let latest=null, seq=0;
  const versions=new Map();
  const requests=[];
  let freed=false;
  const row={id,bytes:7,uploadUntil:new Date(until).toISOString(),payloadVersion:null,sealVersion:sealV};
  function writeUploaded() {
    if(latest!==null) return 412;
    latest="uploaded-version";
    versions.set(latest,{VersionId:latest,ContentLength:bytes,ContentType:epub,ETag:etag,Metadata:{}});
    return 200;
  }
  const store=createStagingSealStore("fixture-bucket",{send:async cmd=>{
    assert.equal(cmd.input.Key,key);
    assert.equal(cmd.input.Bucket,"fixture-bucket");
    requests.push(cmd);
    if(cmd instanceof HeadObjectCommand) {
      if(!latest) throw Error("Unknown current");
      return versions.get(latest);
    }
    if(cmd instanceof PutObjectCommand) {
      if(lateWins && !latest) assert.equal(writeUploaded(),200);
      assert.equal(cmd.input.ContentLength,0);
      assert.equal(cmd.input.ContentType,sealMime);
      if(cmd.input.IfNoneMatch==="*" && latest!==null) throw conflict();
      if(cmd.input.IfMatch && (!latest || versions.get(latest).ETag!==cmd.input.IfMatch)) throw conflict();
      assert.ok(cmd.input.IfNoneMatch==="*" || cmd.input.IfMatch===etag);
      latest="seal-"+ ++seq;
      versions.set(latest,{VersionId:latest,ContentLength:0,ContentType:sealMime,
        ETag:'"'+"b".repeat(32)+'"',Metadata:cmd.input.Metadata});
      if(crashAfterSeal){crashAfterSeal=false;throw Error('PUT result lost');}
      return {VersionId:latest};
    }
    assert.ok(cmd instanceof DeleteObjectCommand);
    assert.ok(latest?.startsWith("seal-"));
    assert.equal(cmd.input.VersionId,"uploaded-version");
    assert.notEqual(cmd.input.VersionId,latest);
    if(deleteFails) throw Error("transient");
    versions.delete(cmd.input.VersionId);
    if(changeSeal){latest="other-unexpected-version";versions.set(latest,{VersionId:latest,ContentLength:0,ContentType:sealMime,Metadata:{"miau-seal":"1"}});}
    return {};
  }});
  const ports={...store,
    stageCandidates:async()=>[{...row}],
    stagePayload:async(i,v)=>{
      assert.equal(i,id);
      if(row.sealVersion!==null || (row.payloadVersion!==null && row.payloadVersion!==v)) return false;
      row.payloadVersion=v; return true;
    },
    stageSeal:async(i,v,seal)=>{
      assert.equal(i,id);
      if(v!==row.payloadVersion || (row.sealVersion!==null && row.sealVersion!==seal))return false;
      row.sealVersion=seal; return true;
    },
    stageFinish:async(i,v,seal)=>{
      assert.equal(i,id);
      assert.equal(v,row.payloadVersion);
      assert.equal(seal,row.sealVersion);
      assert.ok(versions.has(seal));
      assert.equal(versions.has(v),false);
      freed=true; return true;
    },
  };
  return {ports,requests,versions,row,writeUploaded,freed:()=>freed};
}

const early=fixture();
assert.deepEqual(await reconcileEstanteStaging(early.ports,true,()=>dataTime-1),{reconciled:0,skipped:1,failed:0});
assert.equal(early.requests.length,0);
assert.deepEqual(await reconcileEstanteStaging(early.ports,false,()=>dataTime),{reconciled:0,skipped:0,failed:0});
assert.equal(early.requests.length,0);
const empty=fixture();
assert.deepEqual(await reconcileEstanteStaging(empty.ports,true,()=>dataTime),{reconciled:1,skipped:0,failed:0});
assert.equal(empty.freed(),true);
assert.equal(empty.writeUploaded(),412);
assert.equal(empty.versions.size,1);
await assert.rejects(()=>empty.ports.deletePrior(key,empty.row.sealVersion,empty.row.sealVersion),/Cannot delete/);

const inFlight=fixture({lateWins:true});
assert.deepEqual(await reconcileEstanteStaging(inFlight.ports,true,()=>dataTime),{reconciled:1,skipped:0,failed:0});
assert.equal(inFlight.freed(),true);
assert.equal(inFlight.versions.size,1);
assert.equal(inFlight.writeUploaded(),412);
assert.equal(inFlight.requests.filter(c=>c instanceof DeleteObjectCommand).length,1);
assert.deepEqual(await reconcileEstanteStaging(inFlight.ports,true,()=>dataTime),{reconciled:1,skipped:0,failed:0});

for(const opts of [{lateWins:true,deleteFails:true},{lateWins:true,changeSeal:true},{lateWins:true,bytes:8}]) {
  const f=fixture(opts);
  assert.deepEqual(await reconcileEstanteStaging(f.ports,true,()=>dataTime),{reconciled:0,skipped:0,failed:1});
  assert.equal(f.freed(),false);
}
const interrupted=fixture({lateWins:true,crashAfterSeal:true});
assert.deepEqual(await reconcileEstanteStaging(interrupted.ports,true,()=>dataTime),
  {reconciled:0,skipped:0,failed:1});
assert.equal(interrupted.freed(),false);
assert.equal(interrupted.row.payloadVersion,"uploaded-version");
assert.equal(interrupted.versions.size,2);
assert.equal(interrupted.writeUploaded(),412);
assert.deepEqual(await reconcileEstanteStaging(interrupted.ports,true,()=>dataTime),
  {reconciled:1,skipped:0,failed:0});
assert.equal(interrupted.versions.size,1);
assert.equal(interrupted.writeUploaded(),412);
const disputed=fixture({sealV:"expected-seal"});
assert.deepEqual(await reconcileEstanteStaging(disputed.ports,true,()=>dataTime),{reconciled:0,skipped:0,failed:1});
assert.equal(disputed.freed(),false);
console.log("Staging: fake-clock, late conditional upload, exact deletion, seal stability and fail-closed quota passed");
