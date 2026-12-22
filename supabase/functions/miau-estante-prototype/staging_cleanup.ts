// Local candidate. Scheduler-only; must not be exposed through app ingress.
export const stageGraceMs = 5 * 60 * 1000;
export const sealMime = "application/x-miau-estante-seal";
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
export const isStorageVersion = (v: unknown): v is string =>
  typeof v==="string" && v.length>0 && v.length<=1024 && v!=="null" && !/[\p{Cc}\p{Cf}]/u.test(v);

export type StageCandidate = {
  id:string; bytes:number; uploadUntil:string; payloadVersion:string|null; sealVersion:string|null;
};
export type StageCurrent =
  | { kind:"seal"; version:string }
  | { kind:"payload"; version:string; etag:string; bytes:number };
export interface StagingCleanupPorts {
  stageCandidates(): Promise<readonly StageCandidate[]>;
  stagePayload(id:string, payloadVersion:string):Promise<boolean>;
  stageSeal(id:string, payloadVersion:string|null, sealVersion:string):Promise<boolean>;
  stageFinish(id:string, payloadVersion:string|null, sealVersion:string):Promise<boolean>;
  // 412 is acceptable and means resolve by inspecting current. Other
  // ambiguous results fail closed; a retry rediscovers any previously sealed key.
  sealAbsent(key:string):Promise<void>;
  sealPayload(key:string, etag:string):Promise<void>;
  inspect(key:string):Promise<StageCurrent>;
  // Implementations must prove the known seal is still current before deletion.
  deletePrior(key:string, version:string, sealVersion:string):Promise<void>;
}

export async function reconcileEstanteStaging(
  ports: StagingCleanupPorts, enabled=false, now=Date.now,
) {
  const result={reconciled:0,skipped:0,failed:0};
  if (!enabled) return result;
  const candidates=await ports.stageCandidates();
  if(candidates.length>50) throw Error("Staging batch exceeds 50");
  for(const c of candidates) {
    const until=Date.parse(c.uploadUntil);
    if(!uuid.test(c.id) || !Number.isSafeInteger(c.bytes) || c.bytes<1 || c.bytes>33554432 ||
      !Number.isFinite(until) || now()<until+stageGraceMs ||
      (c.payloadVersion!==null && !isStorageVersion(c.payloadVersion)) ||
      (c.sealVersion!==null && !isStorageVersion(c.sealVersion))) {
      result.skipped++; continue;
    }
    const key="staging/"+c.id;
    let payload=c.payloadVersion;
    try {
      if(c.sealVersion===null) await ports.sealAbsent(key);
      let current=await ports.inspect(key);
      if(current.kind==="payload") {
        if(c.sealVersion!==null || current.bytes!==c.bytes || !isStorageVersion(current.version) ||
            (payload!==null && payload!==current.version) ||
            !await ports.stagePayload(c.id,current.version)) throw Error("Unrelated staging payload");
        payload=current.version;
        await ports.sealPayload(key,current.etag);
        current=await ports.inspect(key);
      }
      if(current.kind!=="seal" || !isStorageVersion(current.version) || current.version===payload ||
        (c.sealVersion!==null && c.sealVersion!==current.version) ||
        !await ports.stageSeal(c.id,payload,current.version)) throw Error("Unproven staging seal");
      const seal=current.version;
      if(payload!==null) await ports.deletePrior(key,payload,seal);
      const after=await ports.inspect(key);
      if(after.kind!=="seal" || after.version!==seal || !await ports.stageFinish(c.id,payload,seal))
        throw Error("Staging seal did not remain current");
      result.reconciled++;
    } catch { result.failed++; }
  }
  return result;
}
