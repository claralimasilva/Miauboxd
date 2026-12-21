import assert from "node:assert/strict";
import { createEstanteHandler, MAX_BYTES } from "./routes.ts";
const id="10000000-0000-0000-0000-000000000001";
let pending=false, ready=false, valid=false, revoked=false, limited=false;
const p={id,staging:"staging/a",readyKey:"ready/a",bytes:12,workId:"local",title:"Livro",author:"Pessoa"};
const h=createEstanteHandler({
 verify:async(token)=>token==="owner"?{owner:"a",kind:"account"}:token==="other"?{owner:"b",kind:"account"}:token==="device"&&!revoked?{owner:"a",kind:"device"}:null,
 reserve:async(o)=>o==="a"&&!pending?(pending=true,p):null,
 pending:async(o,i)=>pending&&o==="a"&&i===id?p:null,
 ready:async()=>ready=true,
 list:async(o)=>({items:o==="a"&&ready?[p]:[],nextCursor:null}),
 readable:async(o)=>o==="a"&&ready?"ready/a":null,
 remove:async(o)=>o==="a"&&ready?!(ready=false):false,
 signUpload:async(k,n,m)=>({url:"https://s3.example",fields:{key:k,"Content-Type":m,n:String(n)}}),
 verifyEpub:async()=>valid?"version-a":null,
 promote:async(_,v)=>assert.equal(v,"version-a"),
 signDownload:async()=>"https://s3.example/temporary",
 limit:async()=>!limited,
 pairStart:async()=>({code:"ABC123",pollSecret:"x".repeat(43),expiresIn:300}),
 pairPoll:async()=>({state:"pending"}),
 pairConfirm:async()=>id,
 pairRevoke:async()=>revoked=true,
},["https://app.example"]);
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
