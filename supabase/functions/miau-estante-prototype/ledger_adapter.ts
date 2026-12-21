import type { EstantePorts } from "./routes.ts";
import type { CleanupPorts } from "./cleanup.ts";
import type { StagingCleanupPorts } from "./staging_cleanup.ts";
// Service credentials stay in this adapter; never passed to storage/browser.
export function createLedgerAdapter(config: {
  origin: string; anonKey: string; serviceKey: string; pairingPepper: string;
  fetcher?: typeof fetch;
}): Pick<EstantePorts, "verify"|"reserve"|"pending"|"claimPromotion"|"ready"|"list"|"readable"|"remove"|"pairStart"|"pairPoll"|"pairConfirm"|"pairRevoke"> & Pick<CleanupPorts, "candidates"|"claim"|"finish"> & Pick<StagingCleanupPorts, "stageCandidates"|"stagePayload"|"stageSeal"|"stageFinish"> {
  const url = new URL(config.origin);
  if (url.protocol !== "https:" || url.origin !== config.origin || config.pairingPepper.length < 32) throw Error("Invalid settings");
  const request = config.fetcher ?? fetch;
  function random(size: number) {
    return [...crypto.getRandomValues(new Uint8Array(size))].map(b=>b.toString(16).padStart(2,"0")).join("");
  }
  const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map(x=>x.toString(16).padStart(2,"0")).join("");
  const encode = (s: string) => new TextEncoder().encode(s);
  const codeHasher = crypto.subtle.importKey("raw", encode(config.pairingPepper), {name:"HMAC",hash:"SHA-256"}, false, ["sign"]);
  async function codeDigest(s:string) { return hex(await crypto.subtle.sign("HMAC",await codeHasher,encode(s))); }
  async function digest(s:string) { return hex(await crypto.subtle.digest("SHA-256",encode(s))); }
  async function rpc<T>(op:string, owner:string|null, arg:object):Promise<T> {
    const response=await request(new URL("/rest/v1/rpc/miauboxd_estante_ledger",url),{
      method:"POST", redirect:"error", headers:{apikey:config.serviceKey,authorization:"Bearer "+config.serviceKey,"Content-Type":"application/json"},
      body:JSON.stringify({op,owner_id:owner,arg}),signal:AbortSignal.timeout(8000),
    });
    if(!response.ok) throw Error("Ledger unavailable");
    return await response.json() as T;
  }
  return {
    async verify(bearer) {
      if (bearer.startsWith("miau_device_")) {
        if (!/^miau_device_[0-9a-f]{64}$/.test(bearer)) return null;
        const owner=await rpc<string|null>("device_owner",null,{tokenDigest:await digest(bearer)});
        return owner ? {owner,kind:"device"} : null;
      }
      const response=await request(new URL("/auth/v1/user",url),{
        redirect:"error",headers:{apikey:config.anonKey,authorization:"Bearer "+bearer},
        signal:AbortSignal.timeout(8000),
      });
      if (response.status===401 || response.status===403) return null;
      if (!response.ok) throw Error("Auth unavailable");
      const user=await response.json();
      return typeof user?.id==="string" && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(user.id)
        ? {owner:user.id,kind:"account"} : null;
    },
    reserve:(o,item)=>rpc("reserve",o,item),
    pending:(o,id)=>rpc("pending",o,{id}),
    claimPromotion:(o,id,version)=>rpc("promote_once",o,{id,version}),
    ready:(o,id,version,s3Version)=>rpc("ready",o,{id,version,s3Version}),
    candidates:()=>rpc("cleanup_ready_candidates",null,{}),
    stageCandidates:()=>rpc("cleanup_stage_candidates",null,{}),
    stagePayload:(id,payloadVersion)=>rpc("cleanup_stage_payload",null,{id,payloadVersion}),
    stageSeal:(id,payloadVersion,sealVersion)=>rpc("cleanup_stage_seal",null,{id,payloadVersion,sealVersion}),
    stageFinish:(id,payloadVersion,sealVersion)=>rpc("cleanup_stage_finish",null,{id,payloadVersion,sealVersion}),
    claim:(item)=>rpc("cleanup_ready_claim",null,item),
    async finish(item) {
      if (await rpc("cleanup_ready_finish",null,item)!==true) throw Error("Exact cleanup not recorded");
    },
    list:(o,cursor)=>rpc("list",o,{cursor}),
    readable:(o,id)=>rpc("readable",o,{id}),
    remove:(o,id)=>rpc("remove",o,{id}),
    async pairStart() {
      for (let i=0;i<4;i++) {
        const code=random(4).toUpperCase();
        const pollSecret=random(32);
        const id=await rpc<string|null>("pair_start",null,{codeDigest:await codeDigest(code),pollDigest:await digest(pollSecret)});
        if(id) return {code,pollSecret,expiresIn:300};
      }
      throw Error("Pair unavailable");
    },
    async pairPoll(pollSecret) {
      const token="miau_device_"+random(32);
      const result=await rpc<{state:"pending"|"paired"}|null>("pair_poll",null,{pollDigest:await digest(pollSecret),tokenDigest:await digest(token)});
      return result?.state==="paired" ? {state:"paired",token} : result?.state==="pending" ? {state:"pending"} : null;
    },
    async pairConfirm(o,code) {return rpc("pair_confirm",o,{codeDigest:await codeDigest(code)});},
    pairRevoke:(o,id)=>rpc("pair_revoke",o,{id}),
  };
}
