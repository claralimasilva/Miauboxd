// Run locally once. Store private key only in Supabase Edge Function secrets.
import { createECDH, randomBytes } from 'node:crypto';
import { writeFileSync } from 'node:fs';
const contact=process.argv[2];
if (!contact || !/^mailto:[^\s@]+@[^\s@]+$/.test(contact)) {
  console.error('Usage: node scripts/setup-web-push.mjs mailto:YOUR_CONTACT_EMAIL');
  process.exit(1);
}
const ecdh=createECDH('prime256v1');
ecdh.generateKeys();
const pub=ecdh.getPublicKey().toString('base64url');
const priv=Buffer.concat([Buffer.alloc(32-ecdh.getPrivateKey().length),ecdh.getPrivateKey()]).toString('base64url');
writeFileSync('.miau-web-push.env',[
  'MIAU_WEB_PUSH_PUBLIC_KEY='+pub,
  'MIAU_WEB_PUSH_PRIVATE_KEY='+priv,
  'MIAU_WEB_PUSH_SUBJECT='+contact,
  'MIAU_WEB_PUSH_ENABLED=false',
  'MIAU_WEB_PUSH_DISPATCH_TOKEN='+randomBytes(32).toString('hex'),
  ''
].join('\n'),{mode:0o600,flag:'wx'});
console.log('Public VAPID key (GitHub Actions variable MIAU_WEB_PUSH_PUBLIC_KEY): '+pub);
console.log('Private configuration saved locally in .miau-web-push.env. Never commit or share it.');
