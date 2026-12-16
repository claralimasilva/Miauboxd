// Call only AFTER Auth has verified the same bearer token and returned its user.
function isTraditionalSession(authorization: string, userId: string): boolean {
  try {
    const parts = authorization.slice(7).split('.');
    if (parts.length !== 3) return false;
    const base64 = parts[1].replace(/-/g, '+').replace(/_/g, '/');
    const payload = JSON.parse(atob(base64.padEnd(Math.ceil(base64.length / 4) * 4, '=')));
    return payload.sub === userId && payload.client_id == null;
  } catch { return false; }
}

// Deletion is scoped to the verified caller, never to a client-provided user id.
Deno.serve(async (req: Request) => {
  const reply = (status: number, body: unknown) => Response.json(body, {status});
  if (req.method !== 'POST') return reply(405, {error:'method'});
  const token = req.headers.get('Authorization');
  if (!token?.startsWith('Bearer ')) return reply(401,{error:'unauthorized'});
  const url = Deno.env.get('SUPABASE_URL');
  const anon = Deno.env.get('SUPABASE_ANON_KEY');
  const admin = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !anon || !admin) return reply(503,{error:'unavailable'});
  try {
    const input = await req.json();
    if (input.confirm !== 'EXCLUIR CONTA MIAU' || typeof input.password !== 'string') return reply(400,{error:'confirmation'});
    const current = await fetch(url+'/auth/v1/user',{headers:{apikey:anon,Authorization:token}});
    if (!current.ok) return reply(401,{error:'unauthorized'});
    const user = await current.json();
    if (!user.id || !user.email) return reply(403,{error:'unsupported'});
    if (!isTraditionalSession(token, user.id)) return reply(403,{error:'reauthentication'});
    // Require fresh password verification and verify that it belongs to the same user.
    const reauth = await fetch(url+'/auth/v1/token?grant_type=password',{method:'POST',headers:{apikey:anon,'Content-Type':'application/json'},body:JSON.stringify({email:user.email,password:input.password})});
    if (!reauth.ok) return reply(403,{error:'reauthentication'});
    const verified = await reauth.json();
    if (verified.user?.id !== user.id) return reply(403,{error:'unauthorized'});
    const deleted = await fetch(url+'/auth/v1/admin/users/'+encodeURIComponent(user.id),{method:'DELETE',headers:{apikey:admin,Authorization:'Bearer '+admin}});
    if (!deleted.ok) return reply(502,{error:'delete_failed'});
    return reply(200,{deleted:true});
  } catch { return reply(400,{error:'request_failed'}); }
});