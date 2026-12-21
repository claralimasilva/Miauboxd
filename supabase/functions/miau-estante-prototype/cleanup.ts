// Scheduler-only worker: deliberately not an HTTP endpoint.
export type CleanupCandidate={ key:string; versionId:string; proof:string };
export interface CleanupPorts {
  // Inventory only immutable object versions under ready/. No public/app calls.
  candidates(limit:number):Promise<readonly CleanupCandidate[]>;
  // The repository must atomically claim authorization for the exact version and
  // establish that it can never become readable (durable tombstone or expired
  // reservation past a safety grace). Unknown/missing ledger state denies.
  claim(candidate:CleanupCandidate):Promise<boolean>;
  // Delete exact S3 storage version; an already-absent version is success.
  deleteExact(key:string,versionId:string):Promise<void>;
  // Must be idempotent; failure leaves claim retryable, not reanimated.
  finish(candidate:CleanupCandidate):Promise<void>;
}
export async function cleanEstante(ports:CleanupPorts,enabled=false) {
  const result={removed:0,skipped:0,failed:0};
  if(!enabled)return result;
  const items=await ports.candidates(50);
  if(items.length>50)throw Error("Cleanup batch limit");
  for(const item of items) {
    if(!/^ready\/[0-9a-f-]{36}\/[0-9a-f]{64}$/.test(item.key) ||
       !item.versionId || item.versionId==="null" || item.versionId.length>1024 || !item.proof) {
      result.skipped++; continue;
    }
    try {
      if(!await ports.claim(item)){result.skipped++;continue;}
      await ports.deleteExact(item.key,item.versionId);
      await ports.finish(item);
      result.removed++;
    } catch {result.failed++;}
  }
  return result;
}
