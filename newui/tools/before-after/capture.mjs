// Before/after screenshots: stock MF800 UI vs newui, both fed the same mock data (no device data).
import { spawn } from 'node:child_process';
import { readFileSync, writeFileSync, mkdirSync, mkdtempSync, existsSync, statSync } from 'node:fs';
import { createServer } from 'node:http';
import { join, extname } from 'node:path';
import { tmpdir } from 'node:os';
import vm from 'node:vm';

const REPO = new URL('../../..', import.meta.url).pathname.replace(/\/$/, '');
const STOCK = REPO + '/webui-backup/jetty-full-20261130-1308';
const NEW = REPO + '/newui';
const OUT = process.argv[2] || './shots';
mkdirSync(OUT, { recursive: true });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// ---- mock backend: newui's mock.js run in a vm ----
const store = {};
const W = {};
vm.runInNewContext(readFileSync(NEW + '/js/nui/mock.js', 'utf8'), {
  window: W, setTimeout, Date, Math, JSON, Promise,
  sessionStorage: { getItem: (k) => (k in store ? store[k] : null), setItem: (k, v) => { store[k] = String(v); }, removeItem: (k) => { delete store[k]; } },
});
const now = Date.now();
const SMS = [
  { id: 4, thread: 1, date: now - 6 * 60e3, read: 0, type: 1, address: '+15551230147', body: 'Landing at 6:40, can you pick me up at arrivals?' },
  { id: 3, thread: 2, date: now - 52 * 60e3, read: 0, type: 1, address: 'DemoMobile', body: 'Your 10 GB data pack is active until Dec 30. Balance: 7.2 GB.' },
  { id: 2, thread: 1, date: now - 41 * 60e3, read: 1, type: 2, address: '+15551230147', body: 'Sure, text me when you land.' },
  { id: 1, thread: 3, date: now - 58 * 60e3, read: 1, type: 1, address: '+15559876543', body: 'Your verification code is 482913.' },
];
async function reply(body, side) {
  let q = {}; try { q = JSON.parse(body || '{}'); } catch {}
  const fn = +q.funcNo;
  if (side || fn >= 3000 && fn < 3500 && fn !== 3001 && fn > 3005) {
    if (fn === 3000) return { flag: '1', error_info: 'none', results: [{ token: 'demo' }] };
    if (fn === 3401) return { flag: '1', error_info: 'none', results: [{ messages: SMS }] };
    if (fn === 3405) return { flag: '1', error_info: 'none', results: [{ unread: SMS.filter((m) => !m.read && m.type === 1).length }] };
    return { flag: '1', error_info: 'none', results: [{}] };
  }
  return W.NUI_MOCK.handle(q);
}

// ---- static server: /stock/* and /new/* ----
const MIME = { '.html': 'text/html; charset=utf-8', '.js': 'application/javascript', '.css': 'text/css', '.jpg': 'image/jpeg', '.png': 'image/png', '.gif': 'image/gif', '.json': 'application/json', '.svg': 'image/svg+xml' };
const srv = createServer((req, res) => {
  const u = new URL(req.url, 'http://x');
  if (req.method === 'POST') {
    let b = ''; req.on('data', (c) => (b += c)); req.on('end', async () => {
      res.setHeader('Content-Type', 'application/json'); res.end(JSON.stringify(await reply(b, false)));
    }); return;
  }
  const [, root, ...rest] = u.pathname.split('/');
  const base = root === 'stock' ? STOCK : root === 'new' ? NEW : null;
  let f = base && join(base, rest.join('/') || 'index.html');
  if (!f || !f.startsWith(base) || !existsSync(f) || statSync(f).isDirectory()) { res.statusCode = 404; return res.end(); }
  res.setHeader('Content-Type', MIME[extname(f)] || 'application/octet-stream'); res.end(readFileSync(f));
});
await new Promise((r) => srv.listen(0, '127.0.0.1', r));
const ORIGIN = 'http://127.0.0.1:' + srv.address().port;

// ---- chromium over CDP ----
const PORT = 9800 + Math.floor(Math.random() * 400);
const profile = mkdtempSync(join(tmpdir(), 'nui-gif-'));
const chrome = spawn(process.env.CHROME || 'chromium-browser', ['--headless=new', '--disable-gpu', '--hide-scrollbars', '--disable-web-security',
  `--remote-debugging-port=${PORT}`, `--user-data-dir=${profile}`, '--lang=en-US', 'about:blank'], { stdio: 'ignore' });
let ws, id = 0; const pending = new Map();
for (let i = 0; i < 60 && !ws; i++) {
  try { const l = await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json(); const p = l.find((t) => t.type === 'page');
    if (p) { ws = new WebSocket(p.webSocketDebuggerUrl); await new Promise((r) => (ws.onopen = r)); } } catch {} if (!ws) await sleep(250);
}
const send = (method, params = {}) => new Promise((res, rej) => { const i = ++id; pending.set(i, { res, rej }); ws.send(JSON.stringify({ id: i, method, params })); });
ws.onmessage = async (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) { const p = pending.get(m.id); pending.delete(m.id); m.error ? p.rej(new Error(m.error.message)) : p.res(m.result); return; }
  if (m.method === 'Fetch.requestPaused') {   // anything aimed at the real device is answered by the mock
    const r = m.params.request; const side = r.url.includes(':8088');
    const data = r.method === 'POST' ? await reply(r.postData, side) : null;
    send('Fetch.fulfillRequest', { requestId: m.params.requestId, responseCode: 200,
      responseHeaders: [{ name: 'Content-Type', value: 'application/json' }, { name: 'Access-Control-Allow-Origin', value: '*' }],
      body: Buffer.from(data ? JSON.stringify(data) : '').toString('base64') });
  }
};
await send('Page.enable'); await send('Runtime.enable');
await send('Fetch.enable', { patterns: [{ urlPattern: '*192.168.100.1*' }] });
const ev = (expr) => send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true }).then((r) => r.result.value);
async function view(w, h, mobile) {
  await send('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile, screenWidth: w, screenHeight: h });
  await send('Emulation.setTouchEmulationEnabled', { enabled: mobile });
}
async function go(url, wait = 1500) { await send('Page.navigate', { url }); await sleep(wait); }
async function shot(name) { const r = await send('Page.captureScreenshot', { format: 'png' }); writeFileSync(join(OUT, name + '.png'), Buffer.from(r.data, 'base64')); console.log('shot', name); }

for (const [tag, w, h, mob] of [['d', 1280, 800, false], ['m', 390, 844, true]]) {
  await view(w, h, mob);
  // stock
  await go(ORIGIN + '/stock/index.html');
  await shot(`${tag}-stock-login`);
  await ev(`$('#username').val('admin'); $('#password').val('admin'); $('#login').click(); 1`);
  await sleep(2500);
  await shot(`${tag}-stock-home`);
  await ev(`(document.querySelector('iframe')||{}).src = './wifiSetting.html'; 1`); await sleep(1800);
  await shot(`${tag}-stock-wifi`);
  // new
  await go(ORIGIN + '/new/index.html?mock=off');
  await shot(`${tag}-new-login`);
  await ev(`document.getElementById('u').value='admin'; document.getElementById('p').value='admin'; document.getElementById('go').click(); 1`);
  await sleep(2500);
  await shot(`${tag}-new-home`);
  for (const r of ['wifi', 'devices', 'sms']) { await ev(`location.hash='${r}'; 1`); await sleep(1500); await shot(`${tag}-new-${r}`); }
  await ev(`sessionStorage.clear(); 1`);
}
chrome.kill(); srv.close(); process.exit(0);
