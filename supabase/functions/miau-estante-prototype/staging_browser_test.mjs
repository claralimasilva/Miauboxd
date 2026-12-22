// Local-only browser protocol fixture. Emulates the intended bucket CORS and
// conditional rule; the official offline SigV4 fixture lives in storage_test.ts.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

const fixtureBytes = new Uint8Array([80,75,3,4,0,0,0]);
function listen(handle) {
  const server = createServer(handle).listen(0,"127.0.0.1");
  return once(server,"listening").then(()=>server);
}
const origin = (server) => "http://127.0.0.1:"+server.address().port;
const profile = await mkdtemp(join(tmpdir(),"estante-browser-"));
let web, blockedWeb, bucket, child;
try {
  const expectedHeaders = ["content-type","if-none-match"];
  const preflights = [];
  const writes = [];
  let object=false;
  bucket=await listen(async(req,res)=>{
    if (req.method==="OPTIONS") {
      const h=(req.headers["access-control-request-headers"]??"").split(",").filter(Boolean);
      preflights.push([req.headers.origin,req.headers["access-control-request-method"],h]);
      if(req.headers.origin!==origin(web) || h.some(k=>!expectedHeaders.includes(k))) {
        res.writeHead(403).end(); return;
      }
      res.writeHead(204,{"access-control-allow-origin":origin(web),"access-control-allow-methods":"PUT",
        "access-control-allow-headers":expectedHeaders.join(",")}).end();
      return;
    }
    if(req.method==="PUT"){
      const chunks=[];
      for await(const c of req) chunks.push(c);
      const bytes=Buffer.concat(chunks);
      writes.push([req.headers["content-length"],bytes.length,req.headers["if-none-match"],
        req.headers["content-type"],req.headers.authorization,req.headers.origin]);
      const matches=req.headers.origin===origin(web) && req.headers["if-none-match"]==="*" &&
        req.headers["content-length"]===String(fixtureBytes.length) &&
        req.headers["content-type"]==="application/epub+zip" && bytes.length===fixtureBytes.length;
      const status=!matches?403 : object?412 : 200;
      if (status===200) object=true;
      res.writeHead(status,{"access-control-allow-origin":origin(web)}).end();
      return;
    }
    res.writeHead(404).end();
  });
  const putScript=`
    const bytes=new Uint8Array(${JSON.stringify([...fixtureBytes])});
    async function put(body,extra={}){
      try {
        return (await fetch(${JSON.stringify(origin(bucket)+"/staging/fixture")},{
          method:"PUT",body,headers:{"Content-Type":"application/epub+zip","If-None-Match":"*",...extra},
          credentials:"omit",redirect:"error",
        })).status;
      } catch { return "blocked"; }
    }
  `;
  const blockedPromise=Promise.withResolvers();
  blockedWeb=await listen((req,res)=>{
    if(req.url.startsWith("/done?")) {
      blockedPromise.resolve(new URL(req.url,origin(blockedWeb)).searchParams.get("status"));
      res.end();
    } else {
      res.writeHead(200,{"content-type":"text/html; charset=utf-8"}).end(`<script>${putScript}(async()=>{await fetch("/done?status="+await put(bytes));})();</script>`);
    }
  });
  const done=Promise.withResolvers();
  web=await listen((req,res)=>{
    if(req.url.startsWith("/done?")) {
      done.resolve(JSON.parse(new URL(req.url,origin(web)).searchParams.get("status")));
      res.end();
    } else {
      res.writeHead(200,{"content-type":"text/html; charset=utf-8"}).end(`<script>${putScript}
      (async()=>{
        const values=[await put(new Uint8Array(bytes.length+1)),await put(bytes),await put(bytes),
          await put(bytes,{"X-Fixture-Forbidden":"no"})];
        await fetch("/done?status="+encodeURIComponent(JSON.stringify(values)));
        const frame=document.createElement("iframe");frame.src=${JSON.stringify(origin(blockedWeb))};
        document.body.appendChild(frame);
      })();
      </script><body></body>`);
    }
  });
  child=spawn(process.env.CHROMIUM_BIN??"chromium",["--headless","--no-sandbox","--disable-gpu",
    "--disable-background-networking","--disable-dev-shm-usage",
    "--user-data-dir="+profile,origin(web)],{stdio:"ignore"});
  const run=await Promise.race([Promise.all([done.promise,blockedPromise.promise]),once(child,"exit").then(()=>null),
    new Promise(resolve=>{const timer=setTimeout(()=>resolve(null),10000);timer.unref();})]);
  assert.deepEqual(run,[[403,200,412,"blocked"],"blocked"]);
  assert.deepEqual(writes,[[String(fixtureBytes.length+1),fixtureBytes.length+1,"*","application/epub+zip",undefined,origin(web)],
    ...[0,1].map(()=>[String(fixtureBytes.length),fixtureBytes.length,"*","application/epub+zip",undefined,origin(web)])]);
  assert.ok(preflights.some(([o,m,h])=>o===origin(web)&&m==="PUT"&&JSON.stringify(h)===JSON.stringify(expectedHeaders)));
  assert.ok(preflights.some(([o])=>o===origin(blockedWeb)));
  console.log("Chromium: automatic exact Content-Length, scoped CORS, oversize and replay rejection (simulated bucket)");
} finally {
  if(child?.exitCode===null){child.kill();await once(child,"exit");}
  for(const s of [web,blockedWeb,bucket]) {s?.closeAllConnections(); s?.close();}
  await rm(profile,{recursive:true,force:true,maxRetries:3});
}
