#!/usr/bin/env node
// Headless end-to-end smoke test for the new UI against the mock transport.
// Drives Chromium over the DevTools protocol (Node ≥ 22, no npm deps).
//
//   node tools/smoke.mjs                 # runs all flows, writes screenshots to tools/.shots/
//   CHROME=/usr/bin/chromium node tools/smoke.mjs
import { spawn, spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync, readFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const SHOTS = join(ROOT, 'tools', '.shots');
const CHROME = process.env.CHROME || 'chromium';
const PORT = 9333 + Math.floor(Math.random() * 500);
const base = 'file://' + ROOT + '/';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
mkdirSync(SHOTS, { recursive: true });

const profile = mkdtempSync(join(tmpdir(), 'nui-smoke-'));
const chrome = spawn(CHROME, ['--headless', '--disable-gpu', '--hide-scrollbars', `--remote-debugging-port=${PORT}`,
  `--user-data-dir=${profile}`, '--allow-file-access-from-files', 'about:blank'], { stdio: 'ignore' });

let ws, id = 0; const pending = new Map(); const errors = []; const eventHandlers = [];
async function connect() {
  for (let i = 0; i < 50; i++) {
    try {
      const list = await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json();
      const page = list.find((t) => t.type === 'page');
      if (page) { ws = new WebSocket(page.webSocketDebuggerUrl); break; }
    } catch {}
    await sleep(200);
  }
  await new Promise((r) => ws.addEventListener('open', r));
  ws.addEventListener('message', (m) => {
    const d = JSON.parse(m.data);
    if (d.id && pending.has(d.id)) { pending.get(d.id)(d); pending.delete(d.id); }
    if (d.method) eventHandlers.forEach((h) => h(d));
    if (d.method === 'Runtime.exceptionThrown') errors.push(d.params.exceptionDetails.exception?.description || d.params.exceptionDetails.text);
    if (d.method === 'Runtime.consoleAPICalled' && d.params.type === 'error') errors.push(d.params.args.map((a) => a.value || a.description).join(' '));
  });
  await send('Runtime.enable'); await send('Page.enable');
}
function send(method, params = {}) {
  return new Promise((r) => { const i = ++id; pending.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); });
}
async function js(expr) {
  const r = await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true });
  if (r.result?.exceptionDetails) throw new Error('eval failed: ' + expr + '\n' + JSON.stringify(r.result.exceptionDetails.exception?.description));
  return r.result?.result?.value;
}
async function size(w, h) { await send('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile: w < 600 }); }
async function go(url) { await send('Page.navigate', { url: base + url }); await sleep(900); }
async function shot(name) {
  const r = await send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
  writeFileSync(join(SHOTS, name + '.png'), Buffer.from(r.result.data, 'base64'));
}
async function until(expr, ms = 8000, what = expr) {
  const t0 = Date.now();
  while (Date.now() - t0 < ms) { if (await js(expr)) return true; await sleep(250); }
  throw new Error('timeout waiting for: ' + what);
}
const text = () => js('document.body.innerText');
const click = (sel) => js(`(function(){var e=document.querySelector(${JSON.stringify(sel)});if(!e)throw new Error('no '+${JSON.stringify(sel)});e.click();return true})()`);
const type = (sel, v) => js(`(function(){var e=document.querySelector(${JSON.stringify(sel)});e.value=${JSON.stringify(v)};e.dispatchEvent(new Event('input',{bubbles:true}));return true})()`);
const has = (s) => `document.body.innerText.indexOf(${JSON.stringify(s)})>=0`;
const modalOk = () => click('.modal [data-ok]');

let pass = 0, fail = 0;
async function step(name, fn) {
  try { await fn(); pass++; console.log('  ✓', name); }
  catch (e) { fail++; console.log('  ✗', name, '\n     ', e.message.split('\n')[0]); }
}
async function login(scn) {
  await go('index.html?mock=' + scn);
  await js('sessionStorage.removeItem("nui_mock_state");sessionStorage.removeItem("nui_auth");localStorage.clear();true');
  await go('index.html?mock=' + scn);
  await type('#u', 'admin'); await type('#p', 'admin'); await click('#go');
  await until('location.pathname.endsWith("main.html")', 5000, 'main.html after login');
  await sleep(800);
}

await connect();
console.log('desktop 1280 / phone 375 / small 320, mock transport');

await step('i18n: pt-BR and 中文 have every t() key (tools/i18n-check.mjs)', async () => {
  for (const l of ['pt-BR', 'zh']) {
    const r = spawnSync(process.execPath, [join(ROOT, 'tools', 'i18n-check.mjs'), l], { encoding: 'utf8' });
    if (r.status !== 0) throw new Error(r.stdout.trim().split('\n').slice(0, 6).join(' / '));
  }
});

await step('login rejects a wrong password', async () => {
  await size(375, 800);
  await go('index.html?mock=normal');
  await js('sessionStorage.clear();localStorage.clear();true');
  await go('index.html?mock=normal');
  await type('#u', 'admin'); await type('#p', 'nope'); await click('#go');
  await until('!document.querySelector("#err").hidden', 4000, 'login error');
  await shot('login-error-375');
});
await step('login succeeds and lands on Overview', async () => {
  await type('#p', 'admin'); await click('#go');
  await until('location.pathname.endsWith("main.html")', 5000);
  await until(has('Connected') + '&&' + has('default admin password'), 6000, 'connected + default pw warning');
  await size(1280, 900); await sleep(300); await shot('home-1280');
});
await step('mobile data toggle → funcNo 1004', async () => {
  await click('#dataSw');
  await until(has('Mobile data off'), 6000);
  await until('sessionStorage.getItem("conn_mode")==="1"', 3000);
  await click('#dataSw'); await until('sessionStorage.getItem("conn_mode")==="0"', 6000);
});
await step('devices: list, block (confirm), undo', async () => {
  await js('location.hash="devices"'); await until(has('ESP_3A1F2B'), 6000);
  await click('[data-act="block"][data-mac="24:0A:C4:3A:1F:2B"]');
  await until('document.querySelector(".modal")', 3000); await modalOk();
  await until('!' + has('ESP_3A1F2B') + '||document.querySelector("[data-tab=acl] .n").textContent==="2"', 6000, 'blocked');
  await until('document.querySelector("[data-tab=acl] .n").textContent==="2"', 6000, 'blocked count 2');
  await click('.toast button'); // Undo
  await until('document.querySelector("[data-tab=acl] .n").textContent==="1"', 6000, 'undo → 1 blocked');
});
await step('devices: self and USB rows cannot be kicked/blocked', async () => {
  const r = await js(`[document.querySelector('[data-act=kick][data-mac="3C:28:6D:4A:91:0E"]').disabled, document.querySelector('[data-act=block][data-mac="02:1A:11:F0:00:01"]').disabled]`);
  if (!r[0] || !r[1]) throw new Error('lockout guard missing ' + r);
});
await step('devices: kick removes the client', async () => {
  await click('[data-act="kick"][data-mac="F4:D4:88:7B:22:C1"]');
  await until('!' + has('MacBook-Air'), 6000);
});
await step('devices: invalid MAC rejected, valid MAC blocked, unblock', async () => {
  await click('[data-tab="acl"]'); await type('#macIn', 'zz:12'); await click('#macAdd');
  await until('document.querySelector("#macIn").classList.contains("bad")', 2000);
  await type('#macIn', '00-11-22-33-44-55'); await click('#macAdd');
  await until(has('00:11:22:33:44:55'), 6000);
  await click('[data-act="unblock"][data-mac="00:11:22:33:44:55"]');
  await until('!' + has('00:11:22:33:44:55'), 6000);
});
await step('devices: switch to allow list seeds connected Wi-Fi clients', async () => {
  await click('[data-acl="allow"]'); await until('document.querySelector(".modal")', 3000); await modalOk();
  await until(has('Allow list active'), 20000);
  await click('[data-tab="acl"]');
  await until(has('3C:28:6D:4A:91:0E'), 6000, 'self in allow list');
  const dis = await js('document.querySelector(\'[data-act=unallow][data-mac="3C:28:6D:4A:91:0E"]\').disabled');
  if (!dis) throw new Error('could remove self from allow list');
  await shot('devices-allow-1280');
});
await step('Wi-Fi: rename → restart → verified by read-back', async () => {
  await js('location.hash="wifi"'); await until('document.querySelector("#ssid")', 6000);
  await type('#ssid', 'Casa-4G'); await click('#saveName');
  await until('document.querySelector(".modal")', 3000); await modalOk();
  await until('document.querySelector(".busy")', 3000);
  await shot('wifi-restarting-1280');
  await until(has('Verified'), 30000, 'verified toast');
  if ((await js('document.querySelector("#ssid").value')) !== 'Casa-4G') throw new Error('ssid not re-read');
});
await step('Wi-Fi: password with symbols is rejected', async () => {
  await type('#wpw', 'abc!defgh');
  if (!(await js('document.querySelector("#saveSec").disabled'))) throw new Error('save enabled for invalid pw');
  await type('#wpw', 'Str0ngPassw0rd');
  if (await js('document.querySelector("#saveSec").disabled')) throw new Error('save disabled for valid pw');
});
await step('APN: add profile in slot 2, then use it', async () => {
  await js('location.hash="mobile"'); await until(has('Add profile'), 6000);
  await click('[data-toggle="2"]'); await type('#apn-name', 'Work'); await type('#apn-apn', 'corp.apn'); await click('#apnSave');
  await until(has('corp.apn'), 6000);
  await click('[data-use="2"]'); await modalOk();
  await until('document.querySelectorAll(".chip").length&&[...document.querySelectorAll(".apn")][2].innerText.indexOf("In use")>=0', 6000, 'slot 2 in use');
});
await step('network mode → funcNo 1005', async () => {
  await click('[data-nm="2"]'); await until('sessionStorage.getItem("net_mode")==="2"', 6000);
});
await step('admin password change clears the default-password warning', async () => {
  await js('location.hash="password"'); await until('document.querySelector("#pw0")', 4000);
  await type('#pw0', 'admin'); await type('#pw1', 'newpass1'); await type('#pw2', 'newpass1'); await click('#save');
  await until(has('Admin password updated'), 6000);
  await js('location.hash="home"'); await sleep(800);
  if (await js(has('default admin password'))) throw new Error('warning still shown');
});
await step('restart waits for outage and recovery', async () => {
  await js('location.hash="device"'); await until('document.querySelector("#reboot")', 4000);
  await click('#reboot'); await modalOk();
  await until('document.querySelector(".busy")', 3000);
  await until(has('Hotspot is back online'), 45000);
});
await step('rejected save (scenario reject) shows an error and keeps the form', async () => {
  await login('reject');
  await js('location.hash="wifi"'); await until('document.querySelector("#ssid")', 6000);
  await type('#ssid', 'Nope'); await click('#saveName'); await modalOk();
  await until('document.querySelector(".toast.bad")', 8000, 'error toast');
  if (await js('!!document.querySelector(".busy")')) throw new Error('busy overlay stuck');
});
await step('no-SIM scenario: honest state, data switch disabled', async () => {
  await login('nosim'); await size(375, 800);
  await until(has('No SIM card detected'), 6000);
  if (!(await js('document.querySelector("#dataSw").disabled'))) throw new Error('switch enabled');
  await shot('home-nosim-375');
});
await step('noacl scenario: no kick/block, explains why', async () => {
  await login('noacl'); await js('location.hash="devices"');
  await until(has('access-control add-on'), 6000);
  if (await js('!!document.querySelector("[data-act=kick]")')) throw new Error('kick offered without add-on');
});
await step('stale scenario: shows "not responding" after polls fail', async () => {
  await login('stale'); await until(has('Hotspot not responding'), 40000);
  await shot('home-stale-375');
});
await step('no horizontal scroll at 320px on every page', async () => {
  await login('normal'); await size(320, 700);
  const bad = [];
  for (const p of ['home', 'devices', 'mobile', 'wifi', 'sim', 'device', 'password', 'help']) {
    await js(`location.hash="${p}"`); await sleep(1200);
    const w = await js('document.documentElement.scrollWidth');
    if (w > 320) bad.push(p + '=' + w);
    await shot('p320-' + p);
  }
  if (bad.length) throw new Error('overflow: ' + bad.join(', '));
});
await step('dark theme + 中文 render', async () => {
  await size(1280, 900);
  await js('localStorage.setItem("nui_theme","dark");localStorage.setItem("nui_lang","zh");location.hash="home";location.reload();true');
  await sleep(1500); await until(has('概览'), 5000);
  await shot('home-dark-zh-1280');
});

/* ---------------- Português (Brasil) ---------------- */
// English labels that must not show on a pt-BR page (the DEMO bar is developer text, left out).
const EN_LEAKS = ['Overview', 'Connected devices', 'Mobile network', 'Sign out', 'Mobile data', 'Save', 'Cancel', 'Block list',
  'Allow list', 'Internet source', 'Battery', 'Messages', 'Updated', 'Wi-Fi network', 'Network name', 'Security', 'Password',
  'Connected', 'Devices', 'Received', 'Sent', 'Charging', 'Details', 'Manage', 'Edit', 'Scan', 'Nearby', 'Help', 'System', 'More'];
const ptText = () => js('(function(){var b=document.body.cloneNode(true);b.querySelectorAll(".demo-bar,script").forEach(function(e){e.remove()});return b.innerText})()');
async function ptLeaks(page) {
  const txt = await ptText();
  const leaks = EN_LEAKS.filter((w) => new RegExp('(^|[^\\p{L}])' + w + '([^\\p{L}]|$)', 'u').test(txt));
  if (leaks.length) throw new Error(page + ': English left: ' + leaks.join(', '));
}
// Wrap t() so every key a rendered page asks for, and pt-BR lacks, is recorded.
const ptTrap = () => js(`(function(){if(window.__miss)return true;var o=window.t,T=NUI_I18N.tables['pt-BR'];window.__miss={};
  window.t=function(s,v){if(!(s in T))window.__miss[s]=1;return o(s,v)};return true})()`);
await step('pt-BR: sign-in page, language switch keeps the stock UI key on English', async () => {
  await size(375, 800);
  await go('index.html?mock=normal');
  await js('sessionStorage.clear();localStorage.clear();true');
  await go('index.html?mock=normal');
  await click('[data-l="pt-BR"]');
  await until(has('Entre no seu roteador') + '&&' + has('Usuário'), 3000, 'PT sign-in text');
  const st = await js('[localStorage.getItem("nui_lang"),localStorage.getItem("language"),document.documentElement.lang,document.querySelector("[data-l=\\"pt-BR\\"]").classList.contains("on")].join()');
  if (st !== 'pt-BR,English,pt-BR,true') throw new Error('lang state ' + st);
  await shot('pt-login-375');
  await js('localStorage.removeItem("nui_lang");localStorage.setItem("language","English");true');
});
await step('pt-BR: navigator.language pt-* picks Portuguese', async () => {
  const ua = (await send('Browser.getVersion')).result.userAgent;
  try {
    await send('Emulation.setUserAgentOverride', { userAgent: ua, acceptLanguage: 'pt-BR' });
    await js('localStorage.clear();true'); await go('index.html?mock=normal');
    const l = await js('navigator.language + "|" + NUI_I18N.lang');
    if (!/^pt.*\|pt-BR$/.test(l)) throw new Error('navigator ' + l);
  } finally {
    await send('Emulation.setUserAgentOverride', { userAgent: ua, acceptLanguage: 'en-US' });
  }
});
await step('pt-BR: every page renders in Portuguese, no t() key missing', async () => {
  await login('normal');
  await js('localStorage.setItem("nui_lang","pt-BR");location.reload();true'); await sleep(1500);
  await until(has('Visão geral'), 6000, 'PT overview');
  await ptTrap(); await js('NUI.pollRepeater()');
  await until('!!document.querySelector(\'#side [data-r="uplink"]\')', 6000, 'uplink nav');
  const pages = { home: 'Dados móveis', wifi: 'Nome da rede', devices: 'Quem pode entrar', uplink: 'Origem da internet',
    battery: 'Carga, consumo', sms: 'Mensagens', mobile: 'Modo de rede', sim: 'Chip físico', device: 'Restaurar configurações de fábrica',
    password: 'Senha atual', help: 'Soluções comuns' };
  await size(1280, 900);
  for (const [p, want] of Object.entries(pages)) {
    await js(`location.hash="${p}"`); await until(has(want), 6000, p + ': ' + want);
    await sleep(p === 'battery' || p === 'uplink' ? 900 : 400);
    await ptLeaks(p);
  }
  await js('location.hash="uplink"'); await sleep(300); await click('#scanBtn'); await until(has('Redes por perto'), 8000, 'PT scan list');
  await ptLeaks('uplink scan'); await shot('pt-uplink-scan-1280');
  if (!(await js(has('Não compatível: 5 GHz')))) throw new Error('scan reason not translated');
  const miss = await js('Object.keys(window.__miss)');
  if (miss.length) throw new Error('t() keys missing in pt-BR: ' + miss.join(' | '));
});
await step('pt-BR: numbers and dates use pt-BR formatting', async () => {
  const r = await js(`[NUI.ui.num(3.8,2), NUI.ui.fmtKB(1536), NUI.ui.when(Date.now()-120000), NUI.ui.ago(Date.now()-600000),
    NUI.ui.when(new Date(2020,0,5).getTime())].join('|')`);
  if (r !== '3,80|1,5 MB|há 2 min|Atualizado há 10 min|5 de jan. de 2020') throw new Error(r);
  await js('location.hash="battery"'); await until(has('Tensão'), 6000);
  if (!(await js('/\\d,\\d\\d V/.test(document.body.innerText)'))) throw new Error('voltage without decimal comma');
});
await step('pt-BR: no horizontal scroll at 320px, More sheet and tab bar fit', async () => {
  await size(320, 700);
  const bad = [];
  for (const p of ['home', 'devices', 'mobile', 'wifi', 'uplink', 'sim', 'sms', 'battery', 'device', 'password', 'help']) {
    await js(`location.hash="${p}"`); await sleep(1200);
    const w = await js('document.documentElement.scrollWidth');
    if (w > 320) bad.push(p + '=' + w);
    const cut = await js(`[].filter.call(document.querySelectorAll('#tabbar button span'),function(s){return s.scrollWidth>s.clientWidth+1}).map(function(s){return s.textContent}).join()`);
    if (cut) bad.push(p + ': tab label cut: ' + cut);
    await shot('p320-pt-' + p);
  }
  await click('#moreBtn'); await sleep(400);
  const sheet = await js(`(function(){var s=document.querySelector('.sheet'),seg=s.querySelectorAll('.seg');var r=s.getBoundingClientRect();
    return [document.documentElement.scrollWidth, [].map.call(seg,function(x){return Math.round(x.getBoundingClientRect().right)}).join('/'), Math.round(r.right),
      s.querySelectorAll('[data-l]').length].join(',')})()`);
  const [sw, segR, sheetR, nl] = sheet.split(',');
  if (+sw > 320 || segR.split('/').some((x) => +x > +sheetR) || +nl !== 3) bad.push('sheet ' + sheet);
  await shot('p320-pt-more');
  await js('document.querySelector("#sheetRoot").innerHTML="";true');
  if (bad.length) throw new Error('overflow: ' + bad.join(', '));
  await size(1280, 900);
});

await step('review fix: hostile MAC/name from 1011 cannot inject markup', async () => {
  await login('normal');
  await js(`(function(){var s=JSON.parse(sessionStorage.getItem('nui_mock_state'));
    s.clients.push({name:'<img src=x onerror="window.__pwn=1">',ip:'192.168.100.150',mac:'aa"><img src=x onerror="window.__pwn=2">',media:'wifi'});
    sessionStorage.setItem('nui_mock_state',JSON.stringify(s));return true})()`);
  await js('location.hash="devices"'); await until(has('192.168.100.150'), 8000);
  await sleep(500);
  if (await js('!!window.__pwn || !!document.querySelector("#listCard img")')) throw new Error('markup injected via 1011');
});
await step('review fix: numeric wifi_status 0 shows Wi-Fi Off', async () => {
  await js(`(function(){var s=JSON.parse(sessionStorage.getItem('nui_mock_state'));s.wifi.wifi_status=0;sessionStorage.setItem('nui_mock_state',JSON.stringify(s));return true})()`);
  await js('location.hash="wifi"'); await until(has('Wi-Fi is turned off on the hotspot.'), 8000);
});
await step('review fix: leaving the page mid-recovery stops its poller', async () => {
  await js(`(function(){var s=JSON.parse(sessionStorage.getItem('nui_mock_state'));s.wifi.wifi_status=1;sessionStorage.setItem('nui_mock_state',JSON.stringify(s));return true})()`);
  await js('location.hash="home"'); await sleep(400); await js('location.hash="wifi"');
  await until('document.querySelector("#ssid")', 6000);
  await type('#ssid', 'Leak-Test'); await click('#saveName'); await modalOk();
  await until('document.querySelector(".busy")', 3000);
  await js(`(function(){window.__n={};var h=NUI_MOCK.handle;NUI_MOCK.handle=function(q){window.__n[q.funcNo]=(window.__n[q.funcNo]||0)+1;return h(q)};return true})()`);
  await js('location.hash="sim"'); await sleep(9000);
  const n = await js('JSON.stringify(window.__n)');
  if ((await js('window.__n[1006]||0')) > 0) throw new Error('Wi-Fi read-back still polling after navigation: ' + n);
  if (await js('!!document.querySelector(".busy")')) throw new Error('busy overlay left behind');
});

await step('dev server: unreachable hotspot → labelled demo fallback', async () => {
  const port = 8700 + Math.floor(Math.random() * 200);
  const srv = spawn('python3', [join(ROOT, 'tools', 'devserver.py'), '--device', '127.0.0.1:9', '--port', String(port)], { stdio: 'ignore' });
  try {
    await sleep(800);
    await send('Page.navigate', { url: `http://127.0.0.1:${port}/index.html?mock=off` }); await sleep(1500);
    await until(has('Hotspot unreachable'), 8000, 'fallback banner');
    await type('#u', 'admin'); await type('#p', 'admin'); await click('#go');
    await until('location.pathname.endsWith("main.html")', 6000);
    await until(has('Hotspot unreachable') + '&&' + has('Connected'), 8000);
  } finally { srv.kill(); }
});

await step('live replay (real XHR path, captured MF800 replies): no SIM, empty-body 3001 hides access control', async () => {
  const dp = 8900 + Math.floor(Math.random() * 100), wp = dp + 100;
  const dev = spawn('python3', [join(ROOT, 'tools', 'livereplay.py'), '--port', String(dp)], { stdio: 'ignore' });
  const srv = spawn('python3', [join(ROOT, 'tools', 'devserver.py'), '--device', `127.0.0.1:${dp}`, '--port', String(wp)], { stdio: 'ignore' });
  // Off-device the sidecar URL is the default device address (192.168.100.1:8088). Refuse it here, so the
  // test never reaches a real hotspot and doesn't wait 15 s on a network where that address is silent.
  const refuse = async (d) => { if (d.method === 'Fetch.requestPaused') await send('Fetch.failRequest', { requestId: d.params.requestId, errorReason: 'ConnectionRefused' }); };
  eventHandlers.push(refuse);
  await send('Fetch.enable', { patterns: [{ urlPattern: 'http://192.168.100.1*' }] });
  try {
    await sleep(900); await size(375, 800);
    await send('Page.navigate', { url: `http://127.0.0.1:${wp}/index.html?mock=off` }); await sleep(1200);
    await js('sessionStorage.removeItem("nui_auth");true');
    await type('#u', 'admin'); await type('#p', 'admin'); await click('#go');
    await until('location.pathname.endsWith("main.html")', 6000);
    if (await js('!!document.querySelector(".demo-bar")')) throw new Error('fell back to mock against a live-shaped device');
    await until(has('No SIM card detected'), 8000, 'no-SIM banner');
    const bars = await js('document.querySelectorAll("#pills .bars i.on").length');
    if (bars !== 0) throw new Error('rssi 0 rendered ' + bars + ' bars');
    await shot('live-home-375');
    await js('location.hash="devices"');
    await until(has('access-control add-on') + '&&' + has('No devices connected'), 8000, 'add-on hint + empty list');
    if (await js('!!document.querySelector("[data-acl]")')) throw new Error('access-control controls shown');
    await shot('live-devices-375');
    await js('location.hash="sim"'); await until(has('Absent'), 6000);
  } finally { srv.kill(); dev.kill(); await send('Fetch.disable'); eventHandlers.splice(eventHandlers.indexOf(refuse), 1); }
});

/* ---------------- Wi-Fi repeater: Internet source page (spec 001 §5), mock transport ---------------- */
const repState = (patch) => js(`(function(){var r=JSON.parse(sessionStorage.getItem('nui_mock_rep')||'null')||{mode:'4g',network:null,saved:[],result:'',pendingUntil:0,pending:null,lan:'192.168.100'};
  Object.assign(r, ${JSON.stringify(patch)}); sessionStorage.setItem('nui_mock_rep', JSON.stringify(r)); return true})()`);
async function joinFromScan(ssid, pw) {
  await click('#scanBtn'); await until(`!!document.querySelector('#scanList')`, 8000, 'scan list');
  const i = await js(`[...document.querySelectorAll('[data-net]')].findIndex(function(e){return e.innerText.indexOf(${JSON.stringify(ssid)})>=0})`);
  if (i < 0) throw new Error('no row for ' + ssid);
  await click(`[data-net="${i}"]`); await until('document.querySelector(".modal")', 3000, 'join modal');
  if (pw != null) await type('#jPw', pw);
  await modalOk();
}
await step('Internet source: hidden when the repeater is not installed', async () => {
  await size(1280, 900); await login('norepeater');
  await js('sessionStorage.removeItem("nui_mock_rep");true'); await sleep(1500);
  if (await js('!!document.querySelector(\'#side [data-r="uplink"]\')')) throw new Error('nav shows Internet source');
  await js('location.hash="home"'); await sleep(800);
  if (await js('!!document.querySelector("#src4g,#srcSignin") || document.querySelector("#srcCard").style.display!=="none"')) throw new Error('internet source shown without the repeater');
});
await step('Internet source: nav entry, three modes, scan marks unsupported networks', async () => {
  await login('normal'); await js('sessionStorage.removeItem("nui_mock_rep");true'); await js('NUI.pollRepeater()');
  await until('!!document.querySelector(\'#side [data-r="uplink"]\')', 6000, 'nav entry');
  await js('location.hash="uplink"');
  await until(has('Not connected to any Wi-Fi network'), 6000);
  const n = await js('document.querySelectorAll("[data-mode]").length'); if (n !== 3) throw new Error('modes: ' + n);
  await click('#scanBtn'); await until(has('HomeNet') + '&&' + has('Office-5G'), 8000, 'scan results');
  if (!(await js('[...document.querySelectorAll(".li.net.off")].some(function(e){return /5 GHz/.test(e.innerText)})'))) throw new Error('5 GHz not marked unsupported');
  if (!(await js('[...document.querySelectorAll(".li.net.off")].some(function(e){return /Enterprise/.test(e.innerText)})'))) throw new Error('enterprise not marked');
  await shot('uplink-scan-1280');
});
await step('Internet source: picking Wi-Fi without a network asks for one first', async () => {
  await click('[data-mode="wifi"]'); await until(has('Pick a Wi-Fi network to use first'), 4000);
  if (await js('!!document.querySelector(".modal")')) throw new Error('modal opened without a network');
});
await step('Internet source: join warns the page may move, wrong password is rolled back and explained', async () => {
  await click('#scanBtn'); await until(`!!document.querySelector('#scanList')`, 8000);
  const i = await js(`[...document.querySelectorAll('[data-net]')].findIndex(function(e){return e.innerText.indexOf('HomeNet')>=0})`);
  await click(`[data-net="${i}"]`); await until('document.querySelector(".modal")', 3000);
  if (!(await js(`document.querySelector('.modal').innerText.indexOf('192.168.101.1')>=0`))) throw new Error('no LAN-move warning before the switch');
  await type('#jPw', 'not-the-password'); await modalOk();
  await until('!!document.querySelector(".busy")', 4000, 'switching overlay');
  await until('!document.querySelector(".busy")', 20000, 'switch finished');
  await until(`!!document.querySelector('#lastResult') && document.querySelector('#lastResult').innerText.indexOf('Wrong password')>=0`, 6000, 'explained rollback');
  if (!(await js(has('back on its own internet source')))) throw new Error('did not say how it was recovered');
  await shot('uplink-wrong-pw-1280');
});
await step('Internet source: short password is refused in the form', async () => {
  await click('#scanBtn'); await until(`!!document.querySelector('#scanList')`, 8000);
  await click('[data-net="0"]'); await until('document.querySelector(".modal")', 3000);
  await type('#jPw', 'short'); await modalOk(); await sleep(300);
  if (!(await js('!!document.querySelector(".modal") && document.querySelector("#jPw").classList.contains("bad")'))) throw new Error('short password accepted');
  await click('.modal [data-x]');
});
await step('Internet source: correct password connects; signal, uplink details, channel set by uplink', async () => {
  await joinFromScan('HomeNet', 'correct-horse');
  await until('!document.querySelector(".busy")', 20000, 'switch finished');
  await until(has('Connected to “HomeNet”'), 6000, 'connected toast');
  await until('!!document.querySelector("#upSignal")', 6000, 'signal shown');
  if (!(await js(has('Set by uplink')))) throw new Error('hotspot channel not shown as set by uplink');
  if (await js('!!document.querySelector("#weakWarn")')) throw new Error('weak warning at -58 dBm');
  await shot('uplink-connected-1280');
  await js('NUI.pollRepeater()'); await js('location.hash="wifi"');
  await until('!!document.querySelector("#chLocked")', 6000, 'Wi-Fi page: channel set by uplink');
  await js('location.hash="home"'); await until(`document.querySelector('#srcCard').style.display!=='none' && ${has('Internet via Wi-Fi')} && document.querySelector('#srcCard .ssid').textContent.indexOf('HomeNet')===0`, 6000, 'home source card');
});
await step('Internet source: weak uplink signal warns below -70 dBm', async () => {
  await js('location.hash="uplink"'); await until('!!document.querySelector("#scanBtn")', 6000);
  await joinFromScan('Weak-Signal', 'anything-goes');
  await until('!document.querySelector(".busy")', 20000);
  await until('!!document.querySelector("#weakWarn")', 6000, 'weak-signal warning');
});
await step('Internet source: Wi-Fi only without an uplink says clients have no internet by design', async () => {
  await repState({ mode: 'wifi', network: 'HomeNet', pending: null, down: true });
  await js('location.hash="home"'); await sleep(300); await js('location.hash="uplink"');
  await until('!!document.querySelector("#noUplink")', 6000, 'no-uplink alert');
  if (!(await js(has('by design')))) throw new Error('missing "by design"');
  if (!(await js('!!document.querySelector("#noUplink [data-mode-go]")'))) throw new Error('no mode switch offered');
  await shot('uplink-wifi-only-down-375');
});
await step('Internet source: an update in progress blocks switches with a clear message', async () => {
  await repState({ down: false, holdErr: true });
  await click('[data-mode="4g"]'); await until('document.querySelector(".modal")', 3000); await modalOk();
  await until(has('An update is being installed'), 6000);
  await repState({ holdErr: false });
});
await step('Internet source: no horizontal scroll at 320px', async () => {
  await size(320, 700); await js('location.hash="home"'); await sleep(300); await js('location.hash="uplink"'); await sleep(1500);
  const w = await js('document.documentElement.scrollWidth'); if (w > 320) throw new Error('scrollWidth ' + w);
  await shot('p320-uplink'); await size(1280, 900);
});
/* ---------------- spec 002: Internet source reachability, Overview card, header Wi-Fi pill ---------------- */
const scn = async (s) => { await js(`sessionStorage.setItem('nui_mock', ${JSON.stringify(s)});sessionStorage.removeItem('nui_mock_rep');location.reload();true`); await sleep(1500); };
// Fresh sign-in on a scenario with fresh repeater mock state, then one 3605 poll.
const login2 = async (s) => { await login(s); await js('sessionStorage.removeItem("nui_mock_rep");true'); await js('NUI.pollRepeater()'); };
const visible = (sel) => `(function(){var e=document.querySelector(${JSON.stringify(sel)});return !!e&&e.getClientRects().length>0})()`;
await step('spec 002: Internet source stays in the menu with no sidecar token (remembered "installed")', async () => {
  await size(1280, 900); await login2('normal');
  await until('!!document.querySelector(\'#side [data-r="uplink"]\')', 6000, 'nav entry');
  if ((await js('localStorage.getItem("nui_rep_installed")')) !== '1') throw new Error('installed flag not remembered');
  await scn('expired');
  await until('NUI.repSignin===true', 6000, 'sign-in needed after 3605 auth_required');
  if (!(await js('!!document.querySelector(\'#side [data-r="uplink"]\')'))) throw new Error('nav entry gone without a token');
});
await step('spec 002: Overview asks to sign in again to see the internet source', async () => {
  await js('location.hash="home"'); await until('!!document.querySelector("#srcSignin")', 6000, 'Overview sign-in prompt');
  if (!(await js(has('Sign in again to see the internet source')))) throw new Error('prompt text');
  if (await js(visible('#srcCard'))) throw new Error('card shown without 3605');
  await shot('spec002-home-expired-1280');
});
await step('spec 002: Internet source without a token shows a "Sign in again" card that signs out to sign-in', async () => {
  await js('location.hash="uplink"'); await until('!!document.querySelector("#srcSignin #reauthBtn")', 6000, 'sign-in card');
  if (await js('!!document.querySelector("[data-mode]")')) throw new Error('mode picker shown without a token');
  await shot('spec002-uplink-expired-1280');
  await size(375, 800); await sleep(300);
  if (!(await js(visible('#srcSignin ~ #mobLink')))) throw new Error('no Mobile network link under the sign-in card');
  await shot('spec002-uplink-expired-375');
  await click('#reauthBtn'); await until('location.pathname.endsWith("index.html")', 5000, 'back to sign-in');
  await size(1280, 900);
});
await step('spec 002: without a remembered flag, no token hides the entry (Known Gap)', async () => {
  await login('expired'); await sleep(1200);
  if (await js('!!document.querySelector(\'#side [data-r="uplink"]\')')) throw new Error('entry shown with nothing remembered');
  if (await js('!!document.querySelector("#srcSignin")')) throw new Error('prompt shown with nothing remembered');
});
await step('spec 002: phone tab "Internet" lands on Internet source; Mobile network details link; More starts with Mobile network', async () => {
  await login2('normal'); await size(375, 800);
  await until('!!document.querySelector(\'#tabbar [data-r="uplink"]\')', 6000, 'Internet tab');
  const tabs = await js(`[].map.call(document.querySelectorAll('#tabbar button'),function(b){return b.innerText.trim()}).join('|')`);
  if (tabs !== 'Overview|Internet|Wi-Fi|Devices|More') throw new Error('tabs ' + tabs);
  await click('#tabbar [data-r="uplink"]'); await until('location.hash==="#uplink"', 3000);
  await until(visible('#mobLink'), 6000, 'Mobile network details link');
  const sub = await js('document.querySelector("#mobLink").getAttribute("href")+"|"+document.querySelector("#mobLink .sub").textContent');
  if (sub !== '#mobile|Demo Mobile · LTE · network mode, APN') throw new Error('link ' + sub);
  if (!(await js('document.querySelector(\'#tabbar [data-r="uplink"]\').classList.contains("on")'))) throw new Error('Internet tab not marked');
  await shot('spec002-uplink-tab-375');
  await click('#moreBtn'); await sleep(300);
  const first = await js('document.querySelector(".sheet .nav-item").getAttribute("href")');
  if (first !== '#mobile') throw new Error('More starts with ' + first);
  if (await js('!!document.querySelector(\'.sheet [href="#uplink"]\')')) throw new Error('Internet source listed twice');
  await shot('spec002-more-375');
  await click('.sheet [href="#mobile"]'); await until('location.hash==="#mobile"', 3000);
  await size(1280, 900); await js('location.hash="uplink"'); await until('!!document.querySelector("[data-mode]")', 6000);
  if (await js(visible('#mobLink'))) throw new Error('Mobile network link shown on desktop');
});
await step('spec 002: without the repeater the phone tab stays "Network"', async () => {
  await login('norepeater'); await size(375, 800); await sleep(1200);
  if (!(await js('!!document.querySelector(\'#tabbar [data-r="mobile"]\') && !document.querySelector(\'#tabbar [data-r="uplink"]\')'))) throw new Error('tab bar');
  if ((await js('localStorage.getItem("nui_rep_installed")')) !== '0') throw new Error('not-installed not remembered');
  await size(1280, 900);
});
await step('spec 002: Overview compact card while repeating (SSID, mode, signal, IP, shared channel, last watchdog event)', async () => {
  await size(1280, 900); await login2('repeating');
  await until(visible('#srcCard'), 6000, 'compact card');
  const c = await js(`(function(){var c=document.querySelector('#srcCard'),x=function(s){return c.querySelector(s).textContent.replace(/\\s+/g,' ').trim()};
    return [x('h2'), x('.ssid'), x('#srcSig'), x('#srcIp'), x('#srcCh'), x('#srcEv'), c.querySelector('h2 a').getAttribute('href')].join('|')})()`);
  if (c !== 'Internet via Wi-FiChange|HomeNet Wi-Fi, 4G backup|-58 dBm|IP192.168.1.57|Channel 6 (shared)|Reconnected 2 h ago|#uplink') throw new Error('card ' + JSON.stringify(c));
  if ((await js('document.querySelectorAll("#srcSig .bars i.on").length')) !== 4) throw new Error('-58 dBm should be 4 bars');
  if (await js('!!document.querySelector("#src4g,#srcSignin")')) throw new Error('slim line next to the card');
  await shot('spec002-home-repeating-1280');
});
await step('spec 002: watchdog event left out when empty or unparseable', async () => {
  await repState({ wdAt: 'garbage' }); await js('NUI.pollRepeater()'); await sleep(5600);
  if (await js('!!document.querySelector("#srcEv")')) throw new Error('unparseable event shown');
});
await step('spec 002: Wi-Fi only with the uplink down keeps the "no internet" wording in the card', async () => {
  await repState({ mode: 'wifi', down: true, wdAt: 0 }); await js('NUI.pollRepeater()');
  await until(`document.querySelector('#srcCard h2') && document.querySelector('#srcCard h2').innerText.indexOf('No internet: Wi-Fi uplink down (Wi-Fi only)')>=0`, 7000, 'down wording');
  if (!(await js(`document.querySelector('#srcCard .ssid').innerText.indexOf('Wi-Fi only')>=0`))) throw new Error('mode chip');
  await shot('spec002-home-wifionly-down-1280');
  await repState({ mode: 'wifi_backup', down: false });
});
await step('spec 002: 4G only shows the slim "Use a Wi-Fi network instead" line', async () => {
  await login2('normal');
  await until('!!document.querySelector("#src4g")', 7000, '4G line');
  const l = await js('document.querySelector("#src4g").innerText.replace(/\\s+/g," ")+"|"+document.querySelector("#src4g a").getAttribute("href")');
  if (!/^Internet via 4G .*Use a Wi-Fi network instead →\|#uplink$/.test(l)) throw new Error(l);
  if (await js(visible('#srcCard'))) throw new Error('card on 4G only');
  await shot('spec002-home-4g-1280');
});
await step('spec 002: header Wi-Fi pill before the LTE pill, Online while repeating; Hotspot card shows the uplink IP', async () => {
  await size(1280, 900); await login2('repeating');
  await until('!!document.querySelector("#upPill")', 7000, 'Wi-Fi pill');
  const p = await js(`[].map.call(document.querySelectorAll('#pills .pill'),function(e){return e.innerText.replace(/\\s+/g,' ').trim()}).join('|')`);
  if (!/^Wi-Fi · HomeNet\|LTE\|Demo Mobile\|Online\|/.test(p)) throw new Error('pills ' + p);
  if ((await js('document.querySelectorAll("#upPill .bars i.on").length')) !== 4) throw new Error('pill bars');
  const ip = await js(`(function(){var d=[].filter.call(document.querySelectorAll('#hotCard dt'),function(e){return e.textContent==='Internet IP'})[0];return d.nextElementSibling.textContent})()`);
  if (ip !== '192.168.1.57') throw new Error('Internet IP ' + ip);
  await shot('spec002-header-repeating-1280');
});
await step('spec 002: Online follows Wi-Fi even when 4G data is disconnected; back on 4G it follows 4G again', async () => {
  await js(`(function(){var s=JSON.parse(sessionStorage.getItem('nui_mock_state'));s.radio.netstatus='Disconnected';s.wan.IP='';sessionStorage.setItem('nui_mock_state',JSON.stringify(s));return true})()`);
  // PR #9 review N1: wait for a fresh radio sample that really says Disconnected, else the check passes on
  // the previous (Connected) sample even with 4G-only logic.
  await until(`NUI.radio.data && String(NUI.radio.data.netstatus).toLowerCase()==='disconnected'`, 9000, 'radio sample Disconnected');
  await sleep(300);
  await until(`document.querySelector('#pills .pill.ok') && document.querySelector('#pills .pill.ok').innerText.trim()==='Online'`, 8000, 'Online with 4G disconnected');
  await size(390, 844); await sleep(300);
  const ph = await js(`document.querySelector('#upPill').innerText.trim()+'|'+(document.querySelector('#upPill').getBoundingClientRect().right<=document.querySelector('#pills').getBoundingClientRect().right)`);
  if (ph !== 'Wi-Fi|true') throw new Error('phone pill ' + ph);
  await shot('spec002-header-repeating-390');
  await size(1280, 900);
  await repState({ mode: '4g' }); await js('NUI.pollRepeater()');
  await until(`!document.querySelector('#upPill') && ${has('Offline')}`, 8000, 'Offline on 4G with data disconnected');
  const ip = await js(`(function(){var d=[].filter.call(document.querySelectorAll('#hotCard dt'),function(e){return e.textContent==='Internet IP'})[0];return d.nextElementSibling.textContent})()`);
  if (ip !== '—') throw new Error('Internet IP on 4G without data ' + ip);
});
await step('spec 002: uplink down with 4G up: Offline and no Internet IP (Wi-Fi only); backup retries say "reconnecting" and keep the mode chip', async () => {
  // PR #9 review N4 and N5
  await size(1280, 900); await login2('repeating');
  await until('!!document.querySelector("#upPill")', 7000, 'Wi-Fi pill');
  const ipOf = `(function(){var d=[].filter.call(document.querySelectorAll('#hotCard dt'),function(e){return e.textContent==='Internet IP'})[0];return d.nextElementSibling.textContent})()`;
  await repState({ mode: 'wifi', active: 'none' }); await js('NUI.pollRepeater()');
  await until(`!document.querySelector('#upPill') && ${has('Offline')} && !document.querySelector('#pills .pill.ok')`, 8000, 'Offline in Wi-Fi only with the uplink down while 4G is connected');
  const ip = await js(ipOf);
  if (ip !== '—') throw new Error('Internet IP in Wi-Fi only with the uplink down ' + ip);
  if (!/No internet: Wi-Fi uplink down \(Wi-Fi only\)/.test(await js('document.querySelector("#srcCard").innerText'))) throw new Error('Wi-Fi only down title');
  await repState({ mode: 'wifi_backup', active: 'none' }); await js('NUI.pollRepeater()');
  await until(`/Wi-Fi uplink down, reconnecting/.test(document.querySelector('#srcCard').innerText)`, 8000, 'backup retry title');
  const card = await js('document.querySelector("#srcCard").innerText.replace(/\\s+/g," ")');
  if (/Wi-Fi only/.test(card) || !/Wi-Fi, 4G backup/.test(card)) throw new Error('backup retry card ' + card);
  if (!(await js(has('Offline')))) throw new Error('Offline during backup retries');
  await repState({ active: null }); await js('NUI.pollRepeater()');
  await shot('spec002-uplink-down-1280');
});
await step('spec 002: no horizontal scroll or cut tab labels at 320 px in EN, PT and 中文 (repeating, 4G only, expired)', async () => {
  const bad = [];
  for (const sc of ['repeating', 'normal', 'expired']) {
    await login2(sc === 'expired' ? 'normal' : sc);
    if (sc === 'expired') await scn('expired');
    for (const l of ['en', 'pt-BR', 'zh']) {
      await js(`localStorage.setItem("nui_lang","${l}");location.hash="home";location.reload();true`); await sleep(1500); await size(320, 700);
      await js('NUI.pollRepeater()');
      for (const p of ['home', 'uplink']) {
        await js(`location.hash="${p}"`); await sleep(1300);
        const w = await js('document.documentElement.scrollWidth');
        if (w > 320) bad.push(`${sc}/${l}/${p}=${w}`);
        const cut = await js(`[].filter.call(document.querySelectorAll('#tabbar button span'),function(s){return s.scrollWidth>s.clientWidth+1}).map(function(s){return s.textContent}).join()`);
        if (cut) bad.push(`${sc}/${l}/${p}: tab label cut: ${cut}`);
        const clip = await js(`(function(){var b=document.querySelector('#pills').getBoundingClientRect().right;return [].filter.call(document.querySelectorAll('#pills .pill'),function(e){return e.getBoundingClientRect().right>b+0.5}).length})()`);
        if (clip) bad.push(`${sc}/${l}/${p}: ${clip} header pill(s) clipped`);
        await shot(`spec002-p320-${sc}-${l}-${p}`);
      }
    }
  }
  await js('localStorage.removeItem("nui_lang");true'); await size(1280, 900);
  if (bad.length) throw new Error(bad.join(', '));
});

await step('api.js: every possible LAN address counts as the device', async () => {
  const r = await js(`['192.168.100.1','192.168.101.1','192.168.104.1','192.168.110.1','192.168.111.1','192.168.99.1','10.0.0.1','127.0.0.1'].map(function(h){return NUI_API.isDeviceHost(h)}).join()`);
  if (r !== 'true,true,true,true,false,false,false,false') throw new Error(r);
});
await step('api.js: no mock fallback at a moved device address (192.168.104.1, /ajax refused)', async () => {
  // Serve the UI at http://192.168.104.1/ from the working tree through DevTools Fetch interception;
  // every /ajax and sidecar request is refused, as if the hotspot had stopped answering.
  const seen = [];
  const handler = async (d) => {
    if (d.method !== 'Fetch.requestPaused') return;
    const { requestId, request } = d.params; const u = new URL(request.url); seen.push(request.method + ' ' + u.port + u.pathname);
    const f = join(ROOT, u.pathname === '/' ? 'index.html' : u.pathname.slice(1));
    if (request.method === 'GET' && u.port === '' && existsSync(f)) {
      const ct = f.endsWith('.js') ? 'application/javascript' : f.endsWith('.css') ? 'text/css' : 'text/html';
      await send('Fetch.fulfillRequest', { requestId, responseCode: 200, responseHeaders: [{ name: 'Content-Type', value: ct }], body: readFileSync(f).toString('base64') });
    } else await send('Fetch.failRequest', { requestId, errorReason: 'ConnectionRefused' });
  };
  eventHandlers.push(handler);
  await send('Fetch.enable', { patterns: [{ urlPattern: 'http://192.168.104.1*' }] });
  try {
    await send('Page.navigate', { url: 'http://192.168.104.1/index.html?mock=off' }); await sleep(1500);
    await js('sessionStorage.clear();true');
    await send('Page.navigate', { url: 'http://192.168.104.1/index.html' }); await sleep(1200);
    await type('#u', 'admin'); await type('#p', 'admin'); await click('#go'); await sleep(3500);
    if (await js('!!sessionStorage.getItem("nui_mock")')) throw new Error('switched to mock data at a device address');
    if (await js('!!document.querySelector(".demo-bar")')) throw new Error('demo bar shown at a device address');
    if (!seen.some((x) => /POST .*\/ajax/.test(x))) throw new Error('no /ajax attempt seen: ' + seen.join(', '));
    await shot('device-104-no-mock');
  } finally {
    await send('Fetch.disable'); eventHandlers.splice(eventHandlers.indexOf(handler), 1);
  }
});

if (errors.length) { fail++; console.log('  ✗ page errors:\n     ' + [...new Set(errors)].join('\n     ')); }
console.log(`\n${pass} passed, ${fail} failed · screenshots in ${SHOTS}`);
ws.close(); chrome.kill(); try { rmSync(profile, { recursive: true, force: true }); } catch {}
process.exit(fail ? 1 : 0);
