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

const ACCENT = '#6650C6';

function page(res: Response, title: string, body: string, script = '') {
  const nonce = randomBytes(16).toString('base64');
  res.setHeader(
    'Content-Security-Policy',
    `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; connect-src 'self'; img-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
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
  .dot { width:28px; height:28px; border-radius:8px; background:var(--accent); }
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
</style></head>
<body><main><div class="brand"><span class="dot"></span>Warrantra</div>${body}</main>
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
     var e = h.get('error_description') || q.get('error_description');
     if (e) { document.getElementById('ok').className='hidden'; document.getElementById('bad').className='';
              document.getElementById('why').textContent = e.replace(/\\+/g,' ') + '.'; }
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
    `var h = new URLSearchParams(location.hash.slice(1));
     var token = h.get('access_token'); var err = h.get('error_description');
     history.replaceState(null, '', location.pathname);
     function show(id){ ['form','done','bad'].forEach(function(x){ document.getElementById(x).className = x===id ? '' : 'hidden'; }); }
     if (!token || err) { if (err) document.getElementById('why').textContent = err.replace(/\\+/g,' ') + '.'; show('bad'); }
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
