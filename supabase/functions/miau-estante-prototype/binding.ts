import type { S3Client } from "@aws-sdk/client-s3";
import { createEstanteHandler } from "./routes.ts";
import { createLedgerAdapter } from "./ledger_adapter.ts";
import { createS3Adapter } from "./s3_adapter.ts";

export type EstanteIngress = {
  // Must be invoked only in a protected gateway adapter, not derived from HTTP.
  verifiedContext(request: Request): Promise<{ rateKey: string } | null>;
  // Durable limiter, atomic across runtime instances. Fail closed.
  allow(rateKey: string, route: string): Promise<boolean>;
};
type Config = {
  enabled?: boolean;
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
  const handle = createEstanteHandler({
    ...createLedgerAdapter(config.ledger),
    ...createS3Adapter({ bucket:config.bucket,client:config.s3,uploadOrigin:config.origin.upload,downloadOrigin:config.origin.download }),
    limit: async (request, route) => {
      const key=contexts.get(request);
      if(!key) return false;
      // Global route bucket and client bucket. Charging global last limits
      // amplification by clients already over their individual quota.
      return await config.ingress.allow(key,route) && await config.ingress.allow("global",route);
    },
  },config.origin.web);
  return async request=>{
    try {
      const identity=await config.ingress.verifiedContext(request);
      if(!identity || identity.rateKey==="global" ||
          !/^[A-Za-z0-9:_-]{1,150}$/.test(identity.rateKey)) return unavailable();
      contexts.set(request,identity.rateKey);
      return await handle(request);
    } catch { return unavailable(); }
    finally { contexts.delete(request); }
  };
}
