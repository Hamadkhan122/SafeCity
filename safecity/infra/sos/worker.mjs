// SafeCity V2 push backend candidate. Sending disabled unless PUSH_ENABLED=true.
const PROJECT = 'safecity-2e8bd';
const EMAIL = `safecity-notifications@${PROJECT}.iam.gserviceaccount.com`;
const OAUTH = 'https://oauth2.googleapis.com/token';
const encoder = new TextEncoder();
function reply(data, status = 200) {
  return Response.json(data, {status, headers: {'Cache-Control': 'no-store'}});
}
function account(env) {
  const a = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT);
  if (a.type !== 'service_account' || a.project_id !== PROJECT || a.client_email !== EMAIL ||
      typeof a.private_key !== 'string' || !a.private_key.startsWith('-----BEGIN PRIVATE KEY-----')) {
    throw new Error('Invalid service account configuration');
  }
  return a;
}
function b64url(bytes) {
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
function jwtPart(obj) { return b64url(encoder.encode(JSON.stringify(obj))); }
async function getAccessToken(env, scope='https://www.googleapis.com/auth/firebase.messaging', a=account(env)) {
  const der = Uint8Array.from(atob(a.private_key.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, '')), c => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('pkcs8', der, {name:'RSASSA-PKCS1-v1_5', hash:'SHA-256'}, false, ['sign']);
  const now = Math.floor(Date.now()/1000);
  const unsigned = `${jwtPart({alg:'RS256',typ:'JWT'})}.${jwtPart({iss:a.client_email,scope,aud:OAUTH,iat:now,exp:now+300})}`;
  const sig = new Uint8Array(await crypto.subtle.sign('RSASSA-PKCS1-v1_5',key,encoder.encode(unsigned)));
  const res = await fetch(OAUTH,{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:new URLSearchParams({grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',assertion:`${unsigned}.${b64url(sig)}`})});
  const data = await res.json();
  if (!res.ok || typeof data.access_token !== 'string') return {error:'OAuth exchange failed',upstreamStatus:res.status};
  return {token:data.access_token};
}
const JWKS = 'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';
const STORE = `https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents/`;
const now = () => Math.floor(Date.now()/1000);
const validId = s => typeof s === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(s);
const validToken = s => typeof s === 'string' && s.length >= 20 && s.length <= 2048 && /^[A-Za-z0-9_:\-]+$/.test(s);
class Fault extends Error { constructor(status, code) { super(code); this.status=status; this.code=code; } }
const fail = (status,code) => { throw new Fault(status,code); };
const decode = s => Uint8Array.from(atob(s.replace(/-/g,'+').replace(/_/g,'/')), c=>c.charCodeAt(0));
const parsePart = s => JSON.parse(new TextDecoder().decode(decode(s)));
const random = () => b64url(crypto.getRandomValues(new Uint8Array(32)));
const digest = async s => b64url(new Uint8Array(await crypto.subtle.digest('SHA-256',encoder.encode(s))));
let keyCache = {keys:[], expires:0};
async function identity(req) {
  const header = req.headers.get('Authorization') || '';
  if (!header.startsWith('Bearer ') || header.length > 8192) fail(401,'unauthorized');
  const token = header.slice(7);
  const parts = token.split('.');
  if (parts.length!==3 || parts.some(p=>!p || !/^[A-Za-z0-9_-]+$/.test(p))) fail(401,'unauthorized');
  let h,c;
  try { h=parsePart(parts[0]); c=parsePart(parts[1]); } catch { fail(401,'unauthorized'); }
  const t=now();
  if (h?.alg!=='RS256' || typeof h.kid!=='string' || !c || c.aud!==PROJECT || c.iss!==`https://securetoken.google.com/${PROJECT}` || !validId(c.sub) || !Number.isInteger(c.exp) || c.exp<=t || !Number.isInteger(c.iat) || c.iat>t+30 || !Number.isInteger(c.auth_time) || c.auth_time>t+30 || c.firebase?.sign_in_provider==='anonymous') fail(401,'unauthorized');
  if (keyCache.expires<=t) {
    const res=await fetch(JWKS);
    if (!res.ok) fail(503,'auth_unavailable');
    const data=await res.json();
    if (!Array.isArray(data.keys)) fail(503,'auth_unavailable');
    const age=Number((res.headers.get('Cache-Control')||'').match(/max-age=(\d+)/)?.[1]||60);
    keyCache={keys:data.keys,expires:t+Math.min(age,3600)};
  }
  const jwk=keyCache.keys.find(k=>k.kid===h.kid && k.kty==='RSA');
  if (!jwk) fail(401,'unauthorized');
  let ok=false;
  try {
    const key=await crypto.subtle.importKey('jwk',jwk,{name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'},false,['verify']);
    ok=await crypto.subtle.verify('RSASSA-PKCS1-v1_5',key,decode(parts[2]),encoder.encode(`${parts[0]}.${parts[1]}`));
  } catch { fail(401,'unauthorized'); }
  if (!ok) fail(401,'unauthorized');
  return {uid:c.sub,token};
}
async function body(req) {
  const reader=req.body?.getReader();
  if (!reader) fail(400,'invalid_body');
  let total=0; const chunks=[];
  for (;;) {
    const {done,value}=await reader.read(); if(done) break;
    total+=value.length;
    if(total>8192) { await reader.cancel(); fail(413,'body_too_large'); }
    chunks.push(value);
  }
  const bytes=new Uint8Array(total); let pos=0;
  for(const chunk of chunks) {bytes.set(chunk,pos);pos+=chunk.length;}
  try {const data=JSON.parse(new TextDecoder().decode(bytes)); if(!data || typeof data!=='object' || Array.isArray(data)) throw Error(); return data;} catch {fail(400,'invalid_body');}
}
async function rate(env, uid, kind, seconds, max) {
  const bucket=Math.floor(now()/seconds);
  const result=await env.DB.prepare(`INSERT INTO push_rate_limits (user_id,kind,bucket,count) VALUES (?,?,?,1)
    ON CONFLICT(user_id,kind,bucket) DO UPDATE SET count=count+1 WHERE count < ?`).bind(uid,kind,bucket,max).run();
  if(result.meta.changes!==1) fail(429,'rate_limited');
}
async function doc(auth,...path) {
  const r=await fetch(STORE+path.map(encodeURIComponent).join('/'),{headers:{Authorization:`Bearer ${auth.token}`}});
  if(r.status===404 || r.status===403) fail(403,'not_authorized');
  if(r.status===401) fail(401,'unauthorized');
  if(!r.ok) fail(503,'firestore_unavailable');
  return (await r.json()).fields || {};
}
let accessCache=null;
async function oauth(env) {
  if(accessCache && accessCache.expires>now()) return accessCache.token;
  const a=await getAccessToken(env);
  if(!a.token) fail(502,'fcm_auth_failed');
  // OAuth token response from Google is normally valid for one hour; keep a short cache.
  accessCache={token:a.token,expires:now()+120};
  return a.token;
}
async function send(env, token, content) {
  const access=await oauth(env);
  const r=await fetch(`https://fcm.googleapis.com/v1/projects/${PROJECT}/messages:send`,{method:'POST',headers:{Authorization:`Bearer ${access}`,'Content-Type':'application/json'},body:JSON.stringify({message:{token,...content}})});
  if(r.ok) return 'accepted';
  const data=await r.json().catch(()=>({}));
  const details=data.error?.details;
  if(Array.isArray(details) && details.some(d=>d.errorCode==='UNREGISTERED')) return 'unregistered';
  return 'failed';
}
async function challenge(env,auth,data) {
  if(!validToken(data.token)) fail(400,'invalid_token');
  await rate(env,auth.uid,'challenge',300,3);
  const id=random(), proof=random(), t=now(), hash=await digest(proof);
  await env.DB.prepare('INSERT INTO push_registration_challenges (id,user_id,token,proof_hash,created_at,expires_at) VALUES (?,?,?,?,?,?)').bind(id,auth.uid,data.token,hash,t,t+120).run();
  // Proof goes only to the installation, not the requester HTTP response.
  const result=await send(env,data.token,{data:{kind:'device_challenge',challengeId:id,proof,recipientUid:auth.uid},android:{priority:'NORMAL',ttl:'120s'}});
  if(result!=='accepted') {await env.DB.prepare('DELETE FROM push_registration_challenges WHERE id=?').bind(id).run();fail(502,'challenge_send_failed');}
  return reply({status:'challenge_sent',challengeId:id});
}
async function confirm(env,auth,data) {
  if(!validId(data.challengeId) || !validId(data.proof) || data.proof.length!==43) fail(400,'invalid_challenge');
  await rate(env,auth.uid,'confirm',300,12);
  const hash=await digest(data.proof),t=now();
  // Atomically consume proof. An older challenge must not replace a newer registration.
  const [result]=await env.DB.batch([
    env.DB.prepare(`INSERT INTO device_tokens (token,user_id,created_at,updated_at)
      SELECT token,user_id,created_at,created_at FROM push_registration_challenges
      WHERE id=? AND user_id=? AND proof_hash=? AND expires_at>?
      ON CONFLICT(token) DO UPDATE SET user_id=excluded.user_id,updated_at=excluded.updated_at
      WHERE device_tokens.updated_at<excluded.updated_at`).bind(data.challengeId,auth.uid,hash,t),
    env.DB.prepare('DELETE FROM push_registration_challenges WHERE id=? AND user_id=? AND proof_hash=?').bind(data.challengeId,auth.uid,hash)
  ]);
  if(result.meta.changes!==1) fail(409,'challenge_expired_or_invalid');
  return reply({status:'registered'});
}
async function unregister(env,auth,data) {
  if(!validToken(data.token)) fail(400,'invalid_token');
  await env.DB.batch([
    env.DB.prepare('DELETE FROM push_registration_challenges WHERE user_id=? AND token=?').bind(auth.uid,data.token),
    env.DB.prepare('DELETE FROM device_tokens WHERE user_id=? AND token=?').bind(auth.uid,data.token)
  ]);
  return reply({status:'unregistered'});
}
const str=(f,k)=>f[k]?.stringValue;

// Phone discovery: server-side Auth lookup only; no public user directory.
// PHONE_CONTACTS_ENABLED must be enabled separately after IAM + rules review.
const phoneFormat = value => typeof value === 'string' && /^\+[1-9]\d{7,14}$/.test(value);
let contactAccessCache = null;
async function contactAccess(env) {
  if (contactAccessCache && contactAccessCache.expires > now()) return contactAccessCache.token;
  const a = JSON.parse(env.SAFECITY_CONTACT_SERVICE_ACCOUNT || '{}');
  if (a.type !== 'service_account' || a.project_id !== PROJECT ||
      a.client_email !== `safecity-contacts@${PROJECT}.iam.gserviceaccount.com` ||
      typeof a.private_key !== 'string' || !a.private_key.startsWith('-----BEGIN PRIVATE KEY-----')) fail(503,'contact_service_unavailable');
  const result = await getAccessToken(env, 'https://www.googleapis.com/auth/cloud-platform', a);
  if (!result.token) fail(503, 'contact_service_unavailable');
  contactAccessCache = {token:result.token, expires:now()+120};
  return result.token;
}
async function authLookup(env, selector) {
  const access = await contactAccess(env);
  const response = await fetch(`https://identitytoolkit.googleapis.com/v1/projects/${PROJECT}/accounts:lookup`, {
    method:'POST', headers:{Authorization:`Bearer ${access}`, 'Content-Type':'application/json'}, body:JSON.stringify(selector)
  });
  if (!response.ok) fail(503, 'contact_service_unavailable');
  const data = await response.json();
  if (!Array.isArray(data.users) || data.users.length !== 1) return null;
  const user = data.users[0];
  if (!validId(user.localId) || user.disabled === true || !phoneFormat(user.phoneNumber)) return null;
  return {uid:user.localId, phone:user.phoneNumber, validSince:Number(user.validSince || 0)};
}
async function verifiedSender(env, auth) {
  const user = await authLookup(env,{localId:[auth.uid]});
  // Reject expired/revoked sessions for the new contact-management paths.
  const claims = parsePart(auth.token.split('.')[1]);
  if (!user || user.uid !== auth.uid || !Number.isFinite(user.validSince) || claims.auth_time < user.validSince) return null;
  return user;
}
async function adminGet(env, path) {
  const access = await contactAccess(env);
  const r = await fetch(STORE+path.map(encodeURIComponent).join('/'), {headers:{Authorization:`Bearer ${access}`}});
  if (r.status === 404) return null;
  if (!r.ok) fail(503,'contact_service_unavailable');
  return (await r.json()).fields || {};
}
async function adminPatch(env, path, fields) {
  const access = await contactAccess(env);
  const url = new URL(STORE+path.map(encodeURIComponent).join('/'));
  for (const key of Object.keys(fields)) url.searchParams.append('updateMask.fieldPaths',key);
  const r = await fetch(url,{method:'PATCH',headers:{Authorization:`Bearer ${access}`,'Content-Type':'application/json'},body:JSON.stringify({fields})});
  if (!r.ok) fail(503,'contact_service_unavailable');
}
async function contactSettings(env, auth, data) {
  if (!['enable','disable','status'].includes(data.action)) fail(400,'invalid_action');
  await rate(env,auth.uid,'phone_settings',60,15);
  const path = ['sos_phone_preferences',auth.uid];
  // Disabling remains possible even if the phone is no longer linked.
  if (data.action === 'disable') {
    await adminPatch(env,path,{enabled:{booleanValue:false},phone:{stringValue:''},epoch:{stringValue:random()}});
    return reply({status:'ok',enabled:false});
  }
  const sender = await verifiedSender(env,auth);
  const pref = await adminGet(env,path);
  const enabled = !!sender && pref?.enabled?.booleanValue === true && str(pref,'phone') === sender.phone;
  if (data.action === 'status') return reply({status:'ok',enabled});
  if (!sender) fail(403,'verified_phone_required');
  if (!enabled) {
    await adminPatch(env,path,{enabled:{booleanValue:true},phone:{stringValue:sender.phone},epoch:{stringValue:random()}});
  }
  return reply({status:'ok',enabled:true});
}
async function resolveContact(env, auth, data) {
  if (!phoneFormat(data.phone)) fail(400,'invalid_phone');
  await rate(env,auth.uid,'phone_lookup_minute',60,8);
  await rate(env,auth.uid,'phone_lookup_day',86400,50);
  const sender = await verifiedSender(env,auth);
  const unavailable = () => reply({status:'unavailable'});
  if (!sender || sender.phone === data.phone) return unavailable();
  const contact = await authLookup(env,{phoneNumber:[data.phone]});
  if (!contact || contact.uid === auth.uid || contact.phone !== data.phone) return unavailable();
  const pref = await adminGet(env,['sos_phone_preferences',contact.uid]);
  const epoch = pref && str(pref,'epoch');
  if (!pref || pref.enabled?.booleanValue !== true || str(pref,'phone') !== contact.phone || !validId(epoch)) return unavailable();
  await rate(env,contact.uid,'phone_inbound_hour',3600,60);
  // A short-lived server-created grant binds the exact verified phones and
  // consent epoch. It is not a public lookup table and cannot be written by clients.
  const chatId = random();
  await adminPatch(env,['sos_phone_permissions',contact.uid,'owners',auth.uid],{
    allowed:{booleanValue:true}, phone:{stringValue:contact.phone}, ownerPhone:{stringValue:sender.phone},
    epoch:{stringValue:epoch}, chatId:{stringValue:chatId}, expiresAt:{timestampValue:new Date((now()+300)*1000).toISOString()}
  });
  return reply({status:'linked',contactUid:contact.uid,chatId});
}


// Email contacts: verified Auth email + recipient-controlled one-time approval.
// No UID or account-existence response before acceptance. No public directory.
const emailFormat = v => typeof v === 'string' && v.length <= 254 && /^[^\s@/]+@[^\s@/]+\.[^\s@/]+$/.test(v);
const emailKey = v => typeof v === 'string' ? v.trim().toLowerCase() : '';
async function emailAccount(env, selector) {
  const access = await contactAccess(env);
  const response = await fetch(`https://identitytoolkit.googleapis.com/v1/projects/${PROJECT}/accounts:lookup`, {
    method:'POST',headers:{Authorization:`Bearer ${access}`,'Content-Type':'application/json'},body:JSON.stringify(selector)
  });
  if (!response.ok) fail(503,'contact_service_unavailable');
  const result=await response.json();
  if (!Array.isArray(result.users) || result.users.length!==1) return null;
  const u=result.users[0];
  if (!validId(u.localId) || u.disabled===true || u.emailVerified!==true || !emailFormat(u.email)) return null;
  return {uid:u.localId,email:u.email,validSince:Number(u.validSince||0)};
}
async function createEmailRequest(env,path,fields) {
  const access=await contactAccess(env);
  const url=new URL(STORE+path.map(encodeURIComponent).join('/'));
  // Create-only, so a retry cannot overwrite an accepted or revoked request.
  url.searchParams.set('currentDocument.exists','false');
  const response=await fetch(url,{method:'PATCH',headers:{Authorization:`Bearer ${access}`,'Content-Type':'application/json'},body:JSON.stringify({fields})});
  if (response.status===409 || response.status===412) return;
  if (!response.ok) fail(503,'contact_service_unavailable');
}
async function emailContact(env,auth,data) {
  if (!emailFormat(data.email) || !['request','resolve'].includes(data.action)) fail(400,'invalid_contact');
  const target=emailKey(data.email), requesting=data.action==='request';
  await rate(env,auth.uid,requesting?'email_request_minute':'email_resolve_minute',60,requesting?4:12);
  await rate(env,auth.uid,requesting?'email_request_day':'email_resolve_day',86400,requesting?20:100);
  const sender=await emailAccount(env,{localId:[auth.uid]});
  const claims=parsePart(auth.token.split('.')[1]);
  if (!sender || sender.uid!==auth.uid || !Number.isFinite(sender.validSince) ||
      claims.auth_time<sender.validSince || claims.email_verified!==true || emailKey(claims.email)!==emailKey(sender.email)) fail(403,'verified_email_required');
  const generic=()=>reply({status:requesting?'submitted':'unavailable'});
  if (target===emailKey(sender.email)) return generic();
  const recipient=await emailAccount(env,{email:[target]});
  if (!recipient || recipient.uid===auth.uid || emailKey(recipient.email)!==target) return generic();
  const path=['sos_email_requests',recipient.uid,'owners',auth.uid];
  const invitation=await adminGet(env,path);
  if (invitation && str(invitation,'ownerEmail')===sender.email && str(invitation,'recipientEmail')===recipient.email && str(invitation,'status')==='accepted') {
    const consent=await adminGet(env,['sos_contact_permissions',recipient.uid,'owners',auth.uid]);
    if (consent?.allowed?.booleanValue===true) return reply({status:'linked',contactUid:recipient.uid});
  }
  if (requesting && !invitation) {
    // Limit incoming request creation per recipient without returning identity.
    try { await rate(env,recipient.uid,'email_inbound_day',86400,50); }
    catch (e) { if (e instanceof Fault && e.status===429) return generic(); throw e; }
    await createEmailRequest(env,path,{
      ownerEmail:{stringValue:sender.email},recipientEmail:{stringValue:recipient.email},
      status:{stringValue:'pending'},createdAt:{timestampValue:new Date().toISOString()}
    });
  }
  return generic();
}

async function notify(env,auth,data) {
  const {chatId,messageId}=data;
  if(!validId(chatId)||!validId(messageId)) fail(400,'invalid_message');
  await rate(env,auth.uid,'notify',60,30);
  const chat=await doc(auth,'sos_chats_v2',chatId);
  const owner=str(chat,'ownerId'), contact=str(chat,'contactUid');
  const participants=chat.participants?.arrayValue?.values?.map(v=>v.stringValue);
  if(!validId(owner)||!validId(contact)||owner===contact||str(chat,'chatId')!==chatId||!Array.isArray(participants)||participants.length!==2||participants[0]!==owner||participants[1]!==contact||![owner,contact].includes(auth.uid)) fail(403,'not_authorized');
  if (str(chat,'contactMode') === 'phone') {
    const consent=await doc(auth,'sos_phone_permissions',contact,'owners',owner);
    const pref=await doc(auth,'sos_phone_preferences',contact);
    if(consent.allowed?.booleanValue!==true || pref.enabled?.booleanValue!==true ||
       !validId(str(consent,'epoch')) || str(consent,'epoch')!==str(pref,'epoch') ||
       str(consent,'phone')!==str(chat,'contactPhone') || str(pref,'phone')!==str(chat,'contactPhone') ||
       str(consent,'ownerPhone')!==str(chat,'ownerPhone')) fail(403,'not_authorized');
  } else {
    const consent=await doc(auth,'sos_contact_permissions',contact,'owners',owner);
    if(consent.allowed?.booleanValue!==true) fail(403,'not_authorized');
  }
  const msg=await doc(auth,'sos_chats_v2',chatId,'messages',messageId);
  const type=str(msg,'type'), sender=str(msg,'senderId');
  const time=Date.parse(msg.createdAt?.timestampValue||'')/1000;
  if(!Number.isFinite(time)||time<now()-120||time>now()+10) fail(409,'stale_message');
  const ending=type==='system'&&sender==='system'&&auth.uid===owner&&chat.active?.booleanValue===false;
  const normal=['alert','text','location'].includes(type)&&sender===auth.uid&&chat.active?.booleanValue===true&&(type!=='alert'||auth.uid===owner);
  if(!ending&&!normal) fail(403,'not_authorized');
  const recipient=auth.uid===owner?contact:owner;
  const eventId=await digest(`${chatId}/${messageId}/${recipient}`);
  const claim=await env.DB.prepare(`INSERT INTO notification_events (event_id,chat_id,message_id,recipient_id,status,created_at) VALUES (?,?,?,?,?,?) ON CONFLICT(event_id) DO NOTHING`).bind(eventId,chatId,messageId,recipient,'claimed',now()).run();
  if(claim.meta.changes!==1) return reply({status:'duplicate'});
  const result=await env.DB.prepare('SELECT token,updated_at FROM device_tokens WHERE user_id=? AND updated_at>=? ORDER BY updated_at DESC LIMIT 3').bind(recipient,now()-7*86400).all();
  let accepted=0,failed=0;
  for(const row of result.results||[]) {
    // Recheck binding to reduce logout/rebind races. FCM delivery cannot be recalled.
    const still=await env.DB.prepare('SELECT token FROM device_tokens WHERE token=? AND user_id=? AND updated_at=?').bind(row.token,recipient,row.updated_at).first();
    if(!still) continue;
    let outcome;
    try {outcome=await send(env,row.token,{notification:{title:'SafeCity',body:'Open SafeCity to view a new update.'},data:{kind:'sos_chat',chatId,recipientUid:recipient},android:{priority:'HIGH',ttl:'120s',notification:{visibility:'PRIVATE',tag:chatId}}});} catch {outcome='failed';}
    if(outcome==='accepted') accepted++;
    else {failed++; if(outcome==='unregistered') await env.DB.prepare('DELETE FROM device_tokens WHERE token=? AND user_id=? AND updated_at=?').bind(row.token,recipient,row.updated_at).run();}
  }
  const status=accepted>0?(failed?'partial':'accepted'):(failed?'failed':'no_device');
  await env.DB.prepare('UPDATE notification_events SET status=? WHERE event_id=?').bind(status,eventId).run();
  return reply({status});
}
// SafeCity Connect notification endpoint. No message text or coordinates in FCM.
const connectUid = s => typeof s === 'string' && /^[A-Za-z0-9_-]{20,128}$/.test(s);
async function connectNotify(env,auth,data,deps={doc,adminGet,rate,send}) {
  const {chatId,messageId}=data;
  const pair=typeof chatId==='string'?chatId.split('~'):[];
  if(pair.length!==2 || !pair.every(connectUid) || pair[0]===pair[1] || !validId(messageId)) fail(400,'invalid_message');
  if(!pair.includes(auth.uid) || parsePart(auth.token.split('.')[1]).email_verified!==true) fail(403,'not_authorized');
  await deps.rate(env,auth.uid,'connect_notify',60,30);
  const chat=await deps.doc(auth,'connect_chats',chatId);
  const p=chat.participants?.arrayValue?.values?.map(v=>v.stringValue);
  if(!Array.isArray(p)||p.length!==2||!p.every(connectUid)||p[0]===p[1]||!p.includes(auth.uid)||!pair.every(x=>p.includes(x))) fail(403,'not_authorized');
  const recipient=p.find(x=>x!==auth.uid);
  const msg=await deps.doc(auth,'connect_chats',chatId,'messages',messageId);
  const created=Date.parse(msg.createdAt?.timestampValue||'')/1000;
  if(str(msg,'senderId')!==auth.uid || typeof str(msg,'text')!=='string' || !str(msg,'text').trim() || str(msg,'text').length>2000) fail(403,'not_authorized');
  if(!Number.isFinite(created)||created<now()-120||created>now()+10) fail(409,'stale_message');
  // Read private block documents with the existing scoped contact service account.
  // Fail closed if service account access or Firestore is unavailable.
  const [a,b,ab,ba]=await Promise.all([
    deps.adminGet(env,['connect_directory',auth.uid]),deps.adminGet(env,['connect_directory',recipient]),
    deps.adminGet(env,['connect_private',auth.uid,'blocks',recipient]),deps.adminGet(env,['connect_private',recipient,'blocks',auth.uid])
  ]);
  if(a?.enabled?.booleanValue!==true||b?.enabled?.booleanValue!==true||ab!==null||ba!==null) fail(403,'not_authorized');
  await deps.rate(env,recipient,'connect_inbound',60,60);
  const eventId=await digest(`connect/${chatId}/${messageId}/${recipient}`);
  const claim=await env.DB.prepare(`INSERT INTO notification_events (event_id,chat_id,message_id,recipient_id,status,created_at) VALUES (?,?,?,?,?,?) ON CONFLICT(event_id) DO NOTHING`).bind(eventId,chatId,messageId,recipient,'claimed',now()).run();
  if(claim.meta.changes!==1) return reply({status:'duplicate'});
  const result=await env.DB.prepare('SELECT token,updated_at FROM device_tokens WHERE user_id=? AND updated_at>=? ORDER BY updated_at DESC LIMIT 3').bind(recipient,now()-7*86400).all();
  let accepted=0,failed=0;
  for(const row of result.results||[]) {
    const still=await env.DB.prepare('SELECT token FROM device_tokens WHERE token=? AND user_id=? AND updated_at=?').bind(row.token,recipient,row.updated_at).first();
    if(!still) continue;
    let outcome;
    try {outcome=await deps.send(env,row.token,{notification:{title:'SafeCity',body:'New Connect message. Open SafeCity to view it.'},data:{kind:'connect_chat',chatId,recipientUid:recipient},android:{priority:'HIGH',ttl:'120s',notification:{visibility:'PRIVATE',tag:`connect-${chatId}`}}});} catch {outcome='failed';}
    if(outcome==='accepted') accepted++;
    else {failed++; if(outcome==='unregistered') await env.DB.prepare('DELETE FROM device_tokens WHERE token=? AND user_id=? AND updated_at=?').bind(row.token,recipient,row.updated_at).run();}
  }
  const status=accepted>0?(failed?'partial':'accepted'):(failed?'failed':'no_device');
  await env.DB.prepare('UPDATE notification_events SET status=? WHERE event_id=?').bind(status,eventId).run();
  return reply({status});
}

export default {async fetch(req,env) {
  const path=new URL(req.url).pathname;
  if(req.method==='GET'&&path==='/') return reply({service:'SafeCity Notifications',version:'2.2.0-connect'});
  if(req.method==='GET'&&path==='/health') {
    try {account(env);const r=await env.DB.prepare("SELECT COUNT(*) AS total FROM sqlite_master WHERE type='table' AND name IN ('device_tokens','notification_events','push_registration_challenges','push_rate_limits')").first();return reply({service:'SafeCity Notifications',database:r?.total===4?'connected':'incomplete',credentials:'configured',notificationSending:env.PUSH_ENABLED==='true'?'enabled':'disabled',status:r?.total===4?'ready':'not_ready'},r?.total===4?200:503);} catch {return reply({status:'not_ready'},503);}
  }
  if(req.method!=='POST'||!['/device/challenge','/device/confirm','/device/unregister','/notify','/contact/settings','/contact/resolve','/contact/email','/connect/notify'].includes(path)) return reply({error:'not_found'},404);
  if(env.PUSH_ENABLED!=='true') return reply({error:'sending_disabled'},503);
  try {
    const auth=await identity(req),data=await body(req);
    if (path === '/contact/email') {
      if (env.EMAIL_CONTACTS_ENABLED !== 'true') fail(503,'email_contacts_disabled');
      return await emailContact(env,auth,data);
    }
    if (path === '/contact/settings' || path === '/contact/resolve') {
      if (!(path === '/contact/settings' && data.action === 'disable')) fail(503,'phone_contacts_disabled');
      if (path === '/contact/settings') return await contactSettings(env,auth,data);
      return await resolveContact(env,auth,data);
    }
    if(path==='/device/challenge') return await challenge(env,auth,data);
    if(path==='/device/confirm') return await confirm(env,auth,data);
    if(path==='/device/unregister') return await unregister(env,auth,data);
    if(path==='/connect/notify') {
      if(env.CONNECT_PUSH_ENABLED!=='true') fail(503,'connect_push_disabled');
      return await connectNotify(env,auth,data);
    }
    return await notify(env,auth,data);
  } catch(e) {return e instanceof Fault?reply({error:e.code},e.status):reply({error:'backend_unavailable'},503);}
}};
