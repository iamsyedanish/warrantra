/**
 * Small web pages that email links open: "email confirmed" after sign-up and
 * "set a new password" after a reset request. They work on any phone or
 * computer, so nothing depends on the app catching a deep link.
 *
 * Supabase sends people here with the session in the URL fragment
 * (#access_token=…&type=recovery). The fragment never reaches the server; the
 * page's own script reads it and calls POST /v1/auth/password.
 */
import { randomBytes } from 'node:crypto';
import type { Request, Response } from 'express';
import { PASSWORD_MAX, PASSWORD_MIN } from '../lib/password.js';
import { LOGO_PNG } from './logo.js';

const ACCENT = '#6650C6';

function page(res: Response, title: string, body: string, script = '') {
  const nonce = randomBytes(16).toString('base64');
  res.setHeader(
    'Content-Security-Policy',
    `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; connect-src 'self'; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
  );
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Referrer-Policy', 'no-referrer');
  res.type('html').send(`<!doctype html>
<html lang="en"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>${title} · Warrantra</title>
<style nonce="${nonce}">
  :root { color-scheme: light dark; --bg:#F6F5FB; --card:#fff; --text:#1B1830; --muted:#5E5A73; --line:#E3E0EE; --accent:${ACCENT}; --ok:#1F7A4D; --bad:#B42318; }
  @media (prefers-color-scheme: dark) { :root { --bg:#14131C; --card:#1D1C28; --text:#EEEDF5; --muted:#A9A6BD; --line:#2E2C3D; --accent:#9184D9; --ok:#5CC08E; --bad:#F0857A; } }
  * { box-sizing: border-box; }
  body { margin:0; min-height:100vh; display:flex; align-items:center; justify-content:center; background:var(--bg); color:var(--text);
         font: 16px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Inter, sans-serif; padding: 24px 16px; }
  main { width:100%; max-width:420px; background:var(--card); border:1px solid var(--line); border-radius:20px; padding:28px 24px; }
  .brand { display:flex; align-items:center; gap:10px; font-weight:600; margin-bottom:18px; }
  .logo { width:32px; height:32px; }
  h1 { font-size:24px; line-height:1.25; margin:0 0 8px; }
  p { color:var(--muted); margin:0 0 14px; }
  label { display:block; font-size:14px; font-weight:500; margin:14px 0 6px; }
  input { width:100%; font:inherit; padding:12px 14px; border-radius:12px; border:1px solid var(--line); background:transparent; color:var(--text); }
  input:focus { outline:2px solid var(--accent); outline-offset:1px; }
  button { width:100%; margin-top:18px; font:inherit; font-weight:600; padding:13px; border:0; border-radius:12px; background:var(--accent); color:#fff; cursor:pointer; }
  button:disabled { opacity:.5; cursor:default; }
  ul { list-style:none; padding:0; margin:10px 0 0; font-size:14px; }
  li { color:var(--muted); padding:2px 0; } li.ok { color:var(--ok); } li::before { content:"○ "; } li.ok::before { content:"✓ "; }
  .err { color:var(--bad); font-size:14px; margin-top:10px; min-height:1em; }
  .hidden { display:none; }
  a { color:var(--accent); }
</style></head>
<body><main><div class="brand"><img class="logo" src="/brand/logo.png" alt="">Warrantra</div>${body}</main>
${script ? `<script nonce="${nonce}">${script}</script>` : ''}
</body></html>`);
}

/** Where sign-up confirmation links land. */
export function emailConfirmedPage(_req: Request, res: Response) {
  page(
    res,
    'Email confirmed',
    `<div id="ok"><h1>Your email is confirmed</h1>
       <p>You're all set. Open Warrantra on your phone and sign in with your email and password.</p></div>
     <div id="bad" class="hidden"><h1>This link didn't work</h1>
       <p id="why">The link may have expired or already been used.</p>
       <p>Open Warrantra and try to sign in. If your email still needs confirming, tap <b>Send a new link</b>.</p></div>`,
    `var h = new URLSearchParams(location.hash.slice(1)); var q = new URLSearchParams(location.search);
     var th = q.get('token_hash'), type = q.get('type') || 'signup';
     function bad(e){ document.getElementById('ok').className='hidden'; document.getElementById('bad').className='';
              if (e) document.getElementById('why').textContent = String(e).replace(/\\+/g,' ').replace(/\\.$/,'') + '.'; }
     var e = h.get('error_description') || q.get('error_description');
     if (e) bad(e);
     if (th) {
       document.getElementById('ok').className='hidden';
       fetch('/v1/auth/verify-link', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify({ token_hash: th, type: type }) })
         .then(function(r){ return r.json().then(function(j){ return { ok: r.ok, j: j }; }); })
         .then(function(x){ if (x.ok) document.getElementById('ok').className=''; else bad(x.j && x.j.error && x.j.error.message); })
         .catch(function(){ bad("Couldn't reach Warrantra. Check your connection and open the link again"); });
     }
     history.replaceState(null, '', location.pathname);`,
  );
}

/** Where password-reset links land: set a new password with the same rules as the app. */
export function resetPasswordPage(_req: Request, res: Response) {
  page(
    res,
    'Set a new password',
    `<div id="form"><h1>Set a new password</h1>
       <p>Choose a password you don't use anywhere else.</p>
       <label for="pw">New password</label><input id="pw" type="password" autocomplete="new-password" maxlength="${PASSWORD_MAX}">
       <ul id="rules">
         <li data-r="len">At least ${PASSWORD_MIN} characters</li>
         <li data-r="letter">A letter</li>
         <li data-r="digit">A number</li>
       </ul>
       <label for="pw2">Repeat new password</label><input id="pw2" type="password" autocomplete="new-password" maxlength="${PASSWORD_MAX}">
       <div class="err" id="err"></div>
       <button id="go" disabled>Save new password</button></div>
     <div id="done" class="hidden"><h1>Password changed</h1><p>Open Warrantra and sign in with your new password.</p></div>
     <div id="bad" class="hidden"><h1>This link didn't work</h1>
       <p id="why">Reset links expire after an hour and work once.</p>
       <p>Open Warrantra, tap <b>Forgot password?</b> and request a new link.</p></div>`,
    `var h = new URLSearchParams(location.hash.slice(1)); var q = new URLSearchParams(location.search);
     var token = h.get('access_token'); var err = h.get('error_description'); var th = q.get('token_hash');
     history.replaceState(null, '', location.pathname);
     function show(id){ ['form','done','bad'].forEach(function(x){ document.getElementById(x).className = x===id ? '' : 'hidden'; }); }
     function fail(m){ if (m) document.getElementById('why').textContent = String(m).replace(/\\+/g,' ').replace(/\\.$/,'') + '.'; show('bad'); }
     if (th) {
       // New-style link: swap the one-time token for a short session first.
       document.getElementById('form').className = 'hidden';
       fetch('/v1/auth/verify-link', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify({ token_hash: th, type: 'recovery' }) })
         .then(function(r){ return r.json().then(function(j){ return { ok: r.ok, j: j }; }); })
         .then(function(x){
           var sess = x.ok && x.j && x.j.data && x.j.data.session;
           if (sess && sess.access_token) { token = sess.access_token; show('form'); } else fail(x.j && x.j.error && x.j.error.message);
         })
         .catch(function(){ fail("Couldn't reach Warrantra. Check your connection and open the link again"); });
     } else if (!token || err) fail(err);
     var pw = document.getElementById('pw'), pw2 = document.getElementById('pw2'), go = document.getElementById('go'), msg = document.getElementById('err');
     function check(){
       var v = pw.value, ok = { len: v.length >= ${PASSWORD_MIN}, letter: /[A-Za-z]/.test(v), digit: /\\d/.test(v) };
       document.querySelectorAll('#rules li').forEach(function(li){ li.className = ok[li.dataset.r] ? 'ok' : ''; });
       var all = ok.len && ok.letter && ok.digit, same = v === pw2.value;
       msg.textContent = pw2.value && !same ? "Passwords don't match" : '';
       go.disabled = !(all && same);
     }
     pw.addEventListener('input', check); pw2.addEventListener('input', check);
     go.addEventListener('click', function(){
       go.disabled = true; msg.textContent = '';
       fetch('/v1/auth/password', { method:'POST', headers:{ 'Content-Type':'application/json', 'Authorization':'Bearer ' + token }, body: JSON.stringify({ password: pw.value }) })
         .then(function(r){ return r.json().then(function(j){ return { ok: r.ok, j: j }; }); })
         .then(function(x){
           if (x.ok) { show('done'); token = null; return; }
           var e = x.j && x.j.error, issues = e && e.details && e.details.issues;
           msg.textContent = issues && issues.length ? issues.map(function(i){ return i.message; }).join('. ') : ((e && e.message) || 'Something went wrong. Request a new link from the app.');
           if (e && (e.code === 'invalid_token' || e.code === 'reauthentication_required')) show('bad');
           go.disabled = false;
         })
         .catch(function(){ msg.textContent = "Couldn't reach Warrantra. Check your connection and try again."; go.disabled = false; });
     });`,
  );
}

/**
 * Android App Links: lets links on this domain under /auth/ open the app
 * directly. Certificates: Play app signing, the upload key (sideloaded release
 * builds) and the shared Android debug key (emulator builds).
 */
const ANDROID_CERTS = [
  'FE:9E:6C:8A:D9:91:F4:87:FB:54:1F:6D:0E:E9:7E:CA:C7:76:15:98:97:11:78:B4:50:F0:96:34:FC:6B:F6:73',
  '29:6F:30:4F:41:87:35:ED:87:74:8C:89:DE:98:D9:67:89:34:79:19:CE:A0:45:20:C5:B0:E3:B1:00:FA:6A:E7',
  '38:C8:77:F9:04:F3:D7:C0:89:3D:2B:E5:41:9F:1D:B8:65:DD:95:EF:F3:2D:59:49:24:DB:04:FD:F0:95:D4:E4',
];

export function assetLinks(_req: Request, res: Response) {
  res.setHeader('Cache-Control', 'public, max-age=3600');
  res.json([
    {
      relation: ['delegate_permission/common.handle_all_urls'],
      target: { namespace: 'android_app', package_name: 'com.warrantra.app', sha256_cert_fingerprints: ANDROID_CERTS },
    },
  ]);
}

/** The logo, for emails (any mail client may load it) and the pages above. */
export function logoImage(_req: Request, res: Response) {
  res.setHeader('Cross-Origin-Resource-Policy', 'cross-origin');
  res.setHeader('Cache-Control', 'public, max-age=604800');
  res.type('png').send(LOGO_PNG);
}

const fetchJson = `function post(path, body){ return fetch(path, { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify(body) })
       .then(function(r){ return r.json().then(function(j){ return { ok: r.ok, j: j }; }); }); }`;

/** Delete an account without the app (Google Play requirement). Step 1: ask for the email. */
export function accountDeletionPage(_req: Request, res: Response) {
  page(
    res,
    'Delete your account',
    `<div id="form"><h1>Delete your Warrantra account</h1>
       <p>Enter the email you use for Warrantra. We'll send a link to confirm it's you.</p>
       <p>Deleting removes your purchases, documents, reminders and claims. Some billing and legal records are kept as our retention schedule requires.</p>
       <label for="email">Email</label><input id="email" type="email" autocomplete="email">
       <div class="err" id="err"></div>
       <button id="go">Send confirmation link</button></div>
     <div id="sent" class="hidden"><h1>Check your email</h1>
       <p>If an account uses that email, a confirmation link is on its way. It works for 24 hours.</p>
       <p>Deleting your account does not cancel a Google Play or App Store subscription. Cancel it in your store account settings.</p></div>`,
    `${fetchJson}
     var go = document.getElementById('go'), msg = document.getElementById('err'), em = document.getElementById('email');
     go.addEventListener('click', function(){
       var v = em.value.trim();
       if (!/^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$/.test(v)) { msg.textContent = 'Enter a valid email address.'; return; }
       go.disabled = true; msg.textContent = '';
       post('/v1/public/account-deletion', { email: v }).then(function(x){
         if (x.ok) { document.getElementById('form').className='hidden'; document.getElementById('sent').className=''; return; }
         msg.textContent = (x.j && x.j.error && x.j.error.message) || 'Something went wrong. Try again.'; go.disabled = false;
       }).catch(function(){ msg.textContent = "Couldn't reach Warrantra. Check your connection and try again."; go.disabled = false; });
     });`,
  );
}

/** Step 2: the emailed link. Deleting needs a tap, so link scanners can't trigger it. */
export function accountDeletionVerifyPage(_req: Request, res: Response) {
  page(
    res,
    'Confirm account deletion',
    `<div id="form"><h1>Delete your account?</h1>
       <p>This permanently deletes your Warrantra account and everything in it. It can't be undone.</p>
       <div class="err" id="err"></div>
       <button id="go">Delete my account</button></div>
     <div id="done" class="hidden"><h1>Your account is being deleted</h1>
       <p id="donemsg">We've started deleting your account and its data.</p>
       <p>Deleting your account does not cancel a Google Play or App Store subscription. Cancel it in your store account settings.</p></div>
     <div id="bad" class="hidden"><h1>This link didn't work</h1>
       <p id="why">It may have expired or already been used.</p>
       <p><a href="/account-deletion">Request a new link</a></p></div>`,
    `${fetchJson}
     var token = new URLSearchParams(location.search).get('token');
     history.replaceState(null, '', location.pathname);
     function show(id){ ['form','done','bad'].forEach(function(x){ document.getElementById(x).className = x===id ? '' : 'hidden'; }); }
     if (!token) show('bad');
     var go = document.getElementById('go'), msg = document.getElementById('err');
     go.addEventListener('click', function(){
       go.disabled = true; msg.textContent = '';
       post('/v1/public/account-deletion/verify', { token: token }).then(function(x){
         if (x.ok) { if (x.j && x.j.data && x.j.data.message) document.getElementById('donemsg').textContent = x.j.data.message; show('done'); return; }
         if (x.j && x.j.error && x.j.error.code === 'deletion_link_invalid') { show('bad'); return; }
         msg.textContent = (x.j && x.j.error && x.j.error.message) || 'Something went wrong. Try again.'; go.disabled = false;
       }).catch(function(){ msg.textContent = "Couldn't reach Warrantra. Check your connection and try again."; go.disabled = false; });
     });`,
  );
}
