import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
const vi='3bee197a-a755-40b8-aee8-c755012e040e';
for(const name of ['miau-catalog','miau-web-push-schedule']){
 test(name+' verified bearer scope',()=>{
  const text=readFileSync(new URL('../supabase/functions/'+name+'/index.ts',import.meta.url),'utf8');
  const helper=text.match(/function outsideViagensOAuth\(authorization: string,verifiedId: string\) \{[\s\S]*?\n\}/)?.[0];assert.ok(helper);
  const guard=vm.runInNewContext(helper.replace('authorization: string,verifiedId: string','authorization,verifiedId')+'\n;outsideViagensOAuth',{atob,TextDecoder,Uint8Array});
  const mk=payload=>'Bearer header.'+Buffer.from(JSON.stringify(payload)).toString('base64url')+'.signature';
  assert.equal(guard(mk({sub:'uid'}),'uid'),true);
  assert.equal(guard(mk({sub:'uid',client_id:'47128ba6-85fd-4eae-b1b3-fba54ce7138a'}),'uid'),true);
  assert.equal(guard(mk({sub:'uid',client_id:vi}),'uid'),false);
  assert.equal(guard(mk({sub:'different'}),'uid'),false);
  assert.equal(guard('Bearer invalid','uid'),false);
  assert.ok(text.includes(name==='miau-catalog'?'if (!outsideViagensOAuth(auth,user.id))':'if(!outsideViagensOAuth(bearer,user.id))'));
 });
}
