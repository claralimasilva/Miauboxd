import assert from "node:assert/strict";
import { createEstanteHandler, MAX_BYTES } from "./routes.ts";
const id="10000000-0000-0000-0000-000000000001";
let pending=false, ready=false, valid=false, revoked=false, limited=false;
const p={id,staging:"staging/a",readyKey:"ready/a",bytes:12,workId:"local",title:"Livro",author:"Pessoa"};
const ports = {
 verify:async(token)=>token==="owner"?{owner:"a",kind:"account"}:token==="other"?{owner:"b",kind:"account"}:token==="device"&&!revoked?{owner:"a",kind:"device"}:null,
 reserve:async(o)=>o==="a"&&!pending?(pending=true,p):null,
 pending:async(o,i)=>pending&&o==="a"&&i===id?p:null,
 claimPromotion:async()=>true,
 ready:async(_o,_i,_v,s3Version)=>(assert.equal(s3Version,"ready-storage-version"),ready=true),
 list:async(o)=>({items:o==="a"&&ready?[p]:[],nextCursor:null}),
 readable:async(o)=>o==="a"&&ready?"ready/a":null,
 remove:async(o)=>o==="a"&&ready?!(ready=false):false,
 signUpload:async(k,n,m)=>{
   assert.equal(n,12);
   assert.equal(m,"application/epub+zip");
   return {method:"PUT",url:"https://s3.example/"+k};
 },
 verifyEpub:async()=>valid?"version-a":null,
 promote:async(_,v)=>(assert.equal(v,"version-a"),"ready-storage-version"),
 signDownload:async()=>"https://s3.example/temporary",
 limit:async()=>!limited,
 pairStart:async()=>({code:"ABC123",pollSecret:"x".repeat(43),expiresIn:300}),
 pairPoll:async()=>({state:"pending"}),
 pairConfirm:async()=>id,
 pairRevoke:async()=>revoked=true,
};
const h=createEstanteHandler(ports,["https://app.example"],{deviceAccess:true});
const req=(b,t="owner",origin="https://app.example")=>h(new Request("https://api.example",{
 method:"POST",headers:{"content-type":"application/json",authorization:`Bearer ${t}`,origin},body:JSON.stringify(b),
}));
const begin={action:"begin",bytes:12,title:"Livro",author:"Pessoa",workId:"local"};
assert.equal((await req(begin,"device")).status,403);
assert.equal((await req({...begin,owner:"b"})).status,400);
assert.equal((await req({...begin,bytes:MAX_BYTES+1})).status,400);
assert.equal((await req(begin,"owner","https://evil.example")).status,403);
assert.equal((await req({action:"unknown",x:"x".repeat(4100)})).status,413);
assert.equal((await req(begin)).status,201);
assert.equal((await req(begin)).status,409);
assert.equal((await req({action:"download",id},"device")).status,404);
assert.equal((await req({action:"finalize",id},"other")).status,404);
assert.equal((await req({action:"finalize",id})).status,422);
valid=true;
assert.equal((await req({action:"finalize",id})).status,200);
const result=await (await req({action:"list"},"device")).json();
assert.equal(result.items[0].id,id);
assert.equal(result.items[0].staging,undefined);
assert.equal((await req({action:"download",id},"other")).status,404);
assert.equal((await req({action:"remove",id},"device")).status,403);
assert.equal((await req({action:"pair_poll",pollSecret:"ABC123"})).status,400);
assert.equal((await req({action:"pair_revoke",deviceId:id})).status,200);
assert.equal((await req({action:"list"},"device")).status,401);
limited=true;
assert.equal((await req({action:"pair_start"})).status,429);
console.log("19 defensive handler assertions passed");

const cloudCalls=[];
const cloud=createEstanteHandler({
  ...ports,
  limit:async(_,a)=>(cloudCalls.push(["limit",a]),true),
  verify:async(t)=>(cloudCalls.push(["verify",t]),t==="owner"
    ? {owner:"a",kind:"account"} : t==="other"
      ? {owner:"b",kind:"account"} : t==="other-kind" ? {owner:"a",kind:"device"} : null),
  pairStart:async()=>{assert.fail("pairStart must not be called");},
  pairPoll:async()=>{assert.fail("pairPoll must not be called");},
  pairConfirm:async()=>{assert.fail("pairConfirm must not be called");},
  pairRevoke:async()=>{assert.fail("pairRevoke must not be called");},
  signDownload:async()=>{assert.fail("signDownload must not be called");},
},["https://app.example"]);
function cloudReq(body,token="owner") {
  return cloud(new Request("https://api.example",{
    method:"POST",headers:{"content-type":"application/json",authorization:`Bearer ${token}`,origin:"https://app.example"},
    body:JSON.stringify(body),
  }));
}
for(const action of ["pair_start","pair_poll","pair_confirm","pair_revoke","download"]){
  assert.equal((await cloudReq({action,id})).status,404);
}
assert.deepEqual(cloudCalls,[]);
assert.equal((await cloudReq({action:"list"},"miau_device_"+"a".repeat(64))).status,403);
assert.deepEqual(cloudCalls,[]);
assert.equal((await cloudReq({action:"list"},"other-kind")).status,403);
pending=false; ready=false;
assert.equal((await cloudReq(begin)).status,201);
assert.equal((await cloudReq({action:"finalize",id},"other")).status,404);
assert.equal((await cloudReq({action:"finalize",id})).status,200);
assert.deepEqual((await (await cloudReq({action:"list"},"other")).json()).items,[]);
assert.equal((await (await cloudReq({action:"list"})).json()).items[0].id,id);
assert.equal((await cloudReq({action:"remove",id},"other")).status,404);
assert.equal((await cloudReq({action:"remove",id})).status,200);
assert.deepEqual((await (await cloudReq({action:"list"})).json()).items,[]);
console.log("Account-only upload/list/remove and disabled reader routes passed");
