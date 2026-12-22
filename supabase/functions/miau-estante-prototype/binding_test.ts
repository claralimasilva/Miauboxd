import assert from "node:assert/strict";
import {bindEstante} from "./binding.ts";
import {cleanEstante} from "./cleanup.ts";

let trusted=false;
const charged=[];
let storageBudgetAvailable=false;
let badLimiterResponse=false;
const networkKey="net:"+"a".repeat(64);
const config={
  ledger:{origin:"https://supabase.example",anonKey:"anon",serviceKey:"fake",pairingPepper:"isolated-fixture-pepper-not-live-key",
    fetcher:async(url,init)=>{
      assert.equal(String(url),"https://supabase.example/rest/v1/rpc/miauboxd_estante_consume");
      assert.equal(init.redirect,"error");
      assert.equal(init.headers.authorization,"Bearer fake");
      const charge=JSON.parse(init.body);
      charged.push(charge);
      return Response.json(badLimiterResponse?"true":storageBudgetAvailable);
    }},
  bucket:"fake-estante",s3:{},
  origin:{web:["https://miau.example"],upload:"https://bucket.example",download:"https://bucket.example"},
  ingress:{
    verifiedContext:async()=>trusted?{rateKey:networkKey}:null,
  },
};
const request=()=>new Request("https://endpoint.example",{
  method:"POST",headers:{"Content-Type":"application/json","X-Forwarded-For":"attacker-controlled",origin:"https://miau.example"},
  body:'{"action":"pair_start"}',
});
assert.equal((await bindEstante(config)(request())).status,404);
const handler=bindEstante({...config,enabled:true,deviceAccess:true});
assert.equal((await handler(request())).status,503);
assert.deepEqual(charged,[]);
trusted=true;
assert.equal((await bindEstante({...config,enabled:true})(request())).status,404);
assert.deepEqual(charged,[]);
assert.equal((await handler(request())).status,429);
assert.deepEqual(charged,[{p_rate_key:networkKey,p_route:"pair_start"}]);
badLimiterResponse=true;
assert.equal((await handler(request())).status,503);
assert.equal(charged.length,2);
assert.equal((await bindEstante({...config,enabled:true,
  ingress:{verifiedContext:async()=>({rateKey:"192.0.2.2"})},
})(request())).status,503);
assert.equal(charged.length,2);
badLimiterResponse=false;
storageBudgetAvailable=true;
const listRequest = new Request("https://endpoint.example",{method:"POST",
  headers:{"Content-Type":"application/json"},body:'{"action":"list"}'});
assert.equal((await handler(listRequest)).status,401);
assert.deepEqual(charged[2],{p_rate_key:networkKey,p_route:"list"});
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
