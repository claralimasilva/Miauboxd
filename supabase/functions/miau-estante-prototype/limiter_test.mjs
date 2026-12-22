// Tests an isolated disposable PostgreSQL instance (not a Supabase project).
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import pg from "pg";

const url = new URL(process.env.ESTANTE_FIXTURE_DATABASE_URL);
assert.equal(url.hostname, "127.0.0.1");
assert.equal(url.pathname, "/estante_fixture");
const admin = new pg.Client({connectionString: url.toString()});
await admin.connect();
const clients=[];
const key = i => "net:"+i.toString(16).padStart(64,"0");
const args = (who, route) => [who, route];
const consume = "select public.miauboxd_estante_consume($1,$2) as accepted";
try {
  await admin.query(`create role anon nologin; create role authenticated nologin; create role service_role nologin;
    create schema miauboxd_estante; revoke all on schema miauboxd_estante from public, anon, authenticated;`);
  await admin.query(await readFile(new URL("./limiter.sql",import.meta.url),"utf8"));
  for (const role of ["anon", "authenticated"]) {
    await admin.query("set role "+role);
    await assert.rejects(admin.query(consume,args(key(1),"pair_start")), {code:"42501"});
    await admin.query("reset role");
  }
  await admin.query("set role service_role");
  await assert.rejects(admin.query("select * from miauboxd_estante.rate_buckets"),{code:"42501"});
  assert.equal((await admin.query(consume,args("192.0.2.2","pair_start"))).rows[0].accepted,false);
  assert.equal((await admin.query(consume,args(key(1),"unknown"))).rows[0].accepted,false);
  await admin.query("reset role");
  assert.equal((await admin.query("select count(*)::int as n from miauboxd_estante.rate_buckets")).rows[0].n,0);
  await admin.query(`insert into miauboxd_estante.rate_buckets values
    ('pair_start',-1,'*',24),('pair_start',-1,$1,3)`,[key(1)]);
  for(let i=0;i<8;i++){
    const c = new pg.Client({connectionString:url.toString()});
    clients.push(c);
    await c.connect();
    await c.query("set role service_role");
  }
  const seconds = Number((await admin.query("select extract(second from clock_timestamp())::float as seconds")).rows[0].seconds);
  if (seconds>55) await new Promise(r=>setTimeout(r,(60.2-seconds)*1000));
  const attempt = async (c, i) => (await c.query(consume,args(key(i),"pair_start"))).rows[0].accepted;
  const same = await Promise.all(clients.map(c=>attempt(c,1)));
  assert.equal(same.filter(Boolean).length,3);
  const many = await Promise.all(clients.map(async (c,i)=>{
    const results=[];
    for(let j=0;j<5;j++) results.push(await attempt(c,2+i*5+j));
    return results;
  }));
  assert.equal(many.flat().filter(Boolean).length,21);
  const result=(await admin.query(`select count(*)::int as n, count(distinct minute_epoch)::int as windows,
    max(used) filter(where rate_key='*') as global from miauboxd_estante.rate_buckets`)).rows[0];
  assert.deepEqual(result,{n:23,windows:1,global:24});
  assert.equal((await clients[0].query(consume,args(key(1),"list"))).rows[0].accepted,true);
  console.log("Rate limits passed: privileged RPC, malformed values, rollover, atomic concurrent per-client/global caps, bounded rows.");
} finally {
  await Promise.all(clients.map(c=>c.end()));
  await admin.end();
}
