import assert from "node:assert/strict";
import {bindEstante} from "./binding.ts";
import {cleanEstante} from "./cleanup.ts";

let trusted=false;
const charged=[];
const config={
  ledger:{origin:"https://supabase.example",anonKey:"anon",serviceKey:"fake",pairingPepper:"isolated-fixture-pepper-not-live-key",
    fetcher:async()=>{throw Error("Unexpected backend call");}},
  bucket:"fake-estante",s3:{},
  origin:{web:["https://miau.example"],upload:"https://bucket.example",download:"https://bucket.example"},
  ingress:{
    verifiedContext:async()=>trusted?{rateKey:"network:fixture"}:null,
    allow:async(key,route)=>{charged.push([key,route]);return key!=="global";},
  },
};
const request=()=>new Request("https://endpoint.example",{
  method:"POST",headers:{"Content-Type":"application/json","X-Forwarded-For":"attacker-controlled",origin:"https://miau.example"},
  body:'{"action":"pair_start"}',
});
assert.equal((await bindEstante(config)(request())).status,404);
const handler=bindEstante({...config,enabled:true});
assert.equal((await handler(request())).status,503);
assert.deepEqual(charged,[]);
trusted=true;
assert.equal((await handler(request())).status,429);
assert.deepEqual(charged,[["network:fixture","pair_start"],["global","pair_start"]]);
const id="10000000-0000-0000-0000-000000000001";
const item={key:"ready/"+id+"/"+ "a".repeat(64),versionId:"version-1",proof:"tombstone"};
const calls=[];
let failure=true, finished=false;
const cleanup={
  candidates:async()=>finished?[]:[item,{...item,key:"staging/"+id}],
  claim:async(c)=>c.proof==="tombstone",
  deleteExact:async(k,v)=>{calls.push([k,v]);},
  finish:async()=>{if(failure)throw Error("network");finished=true;},
};
assert.deepEqual(await cleanEstante(cleanup),{removed:0,skipped:0,failed:0});
assert.deepEqual(await cleanEstante(cleanup,true),{removed:0,skipped:1,failed:1});
failure=false;
assert.deepEqual(await cleanEstante(cleanup,true),{removed:1,skipped:1,failed:0});
assert.deepEqual(await cleanEstante(cleanup,true),{removed:0,skipped:0,failed:0});
assert.deepEqual(calls,[[item.key,"version-1"],[item.key,"version-1"]]);
console.log("Ingress and idempotent cleanup fixtures passed");
