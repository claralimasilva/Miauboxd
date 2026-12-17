import {allowedEndpoint,notification} from "./rules.ts";
Deno.test("only real provider hostnames are accepted",()=>{
  for(const s of ["https://fcm.googleapis.com/fcm/send/test","https://web.push.apple.com/Q","https://updates.push.services.mozilla.com/wpush/v2/test","https://wns2.notify.windows.com/path"])if(!allowedEndpoint(s))throw Error("valid endpoint");
  for(const s of ["http://fcm.googleapis.com/a","https://fcm.googleapis.com.evil.test/a","https://fcm.googleapis.com@127.0.0.1/a","https://fcm.googleapis.com:8443/a","https://127.0.0.1/a","https://web.push.apple.com/a#b"])if(allowedEndpoint(s))throw Error("unsafe endpoint");
});
Deno.test("payload uses generic text without personal metadata",()=>{
  const n=notification("social","event");
  if(n.url!=="./"||n.tag!=="event"||!n.body.includes("interação"))throw Error("payload");
});
