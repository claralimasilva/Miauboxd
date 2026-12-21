import type { S3Client } from "@aws-sdk/client-s3";
import { createEstanteHandler } from "./routes.ts";
import { createLedgerAdapter } from "./ledger_adapter.ts";
import { createEstanteLimiter, isEstanteRateKey } from "./limiter.ts";
import { createS3Adapter, createReadyVersionCleaner, createStagingSealStore } from "./s3_adapter.ts";
import { reconcileEstanteStaging } from "./staging_cleanup.ts";
import { cleanEstante } from "./cleanup.ts";

export type EstanteIngress = {
  // Must be invoked only in a protected gateway adapter, not derived from HTTP.
  verifiedContext(request: Request): Promise<{ rateKey: string } | null>;
};
type Config = {
  enabled?: boolean;
  // Deliberately separate: enabling app uploads does not enable e-readers.
  deviceAccess?: boolean;
  ledger: Parameters<typeof createLedgerAdapter>[0];
  bucket: string;
  s3: S3Client;
  origin: { web: readonly string[]; upload: string; download: string };
  ingress: EstanteIngress;
};
const unavailable = () => new Response(null,{status:503,headers:{"cache-control":"no-store"}});
export function bindEstante(config: Config): (request: Request) => Promise<Response> {
  if (config.enabled !== true) return async()=>new Response(null,{status:404});
  const contexts = new WeakMap<Request,string>();
  const consume = createEstanteLimiter(config.ledger);
  const handle = createEstanteHandler({
    ...createLedgerAdapter(config.ledger),
    ...createS3Adapter({ bucket:config.bucket,client:config.s3,uploadOrigin:config.origin.upload,downloadOrigin:config.origin.download }),
    limit: async (request, route) => {
      const key=contexts.get(request);
      if(!key) return false;
      return await consume(key,route);
    },
  },config.origin.web,{deviceAccess:config.deviceAccess === true});
  return async request=>{
    try {
      const identity=await config.ingress.verifiedContext(request);
      if(!identity || !isEstanteRateKey(identity.rateKey)) return unavailable();
      contexts.set(request,identity.rateKey);
      return await handle(request);
    } catch { return unavailable(); }
    finally { contexts.delete(request); }
  };
}

/** Separate scheduler process only; remains disabled unless explicitly configured. */
export function bindEstanteReadyCleanup(config: {
  enabled?: boolean;
  ledger: Parameters<typeof createLedgerAdapter>[0];
  bucket: string;
  cleanupS3: S3Client;
}) {
  if (config.enabled !== true) return async () => ({removed:0,skipped:0,failed:0});
  const {candidates,claim,finish} = createLedgerAdapter(config.ledger);
  const storage = createReadyVersionCleaner(config.bucket, config.cleanupS3);
  return () => cleanEstante({candidates,claim,finish,...storage},true);
}

/** Distinct scheduler using an exact staging-role client; no public route. */
export function bindEstanteStagingCleanup(config: {
  enabled?: boolean;
  ledger: Parameters<typeof createLedgerAdapter>[0];
  bucket: string;
  stagingS3: S3Client;
}) {
  if(config.enabled!==true) return async()=>({reconciled:0,skipped:0,failed:0});
  const {stageCandidates,stagePayload,stageSeal,stageFinish}=createLedgerAdapter(config.ledger);
  const storage=createStagingSealStore(config.bucket,config.stagingS3);
  return ()=>reconcileEstanteStaging({stageCandidates,stagePayload,stageSeal,stageFinish,...storage},true);
}
