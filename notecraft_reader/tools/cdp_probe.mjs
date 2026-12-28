// 诊断用：分步打印，看 CDP 到底卡在哪一步。
// 用法: node tools/cdp_probe.mjs <端口> <URL> <等待毫秒>
import fs from 'node:fs';

const [port, url, waitArg] = process.argv.slice(2);
const waitMs = Number(waitArg || 8000);
const t0 = Date.now();
const log = (...a) => console.log(`[${String(Date.now() - t0).padStart(6)}ms]`, ...a);

const res = await fetch(`http://127.0.0.1:${port}/json/list`);
const list = await res.json();
const pages = list.filter((t) => t.type === 'page' && t.webSocketDebuggerUrl);
log('targets:', pages.map((p) => p.url).join(' | '));
const page = pages[0];
log('using', page.url);

const ws = new WebSocket(page.webSocketDebuggerUrl);
let seq = 0;
const pending = new Map();
const events = [];

ws.addEventListener('message', (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) {
    pending.get(msg.id)(msg);
    pending.delete(msg.id);
    return;
  }
  events.push(msg.method);
  if (msg.method === 'Runtime.exceptionThrown') {
    log('EXCEPTION', msg.params.exceptionDetails?.exception?.description?.slice(0, 400));
  }
});

function send(method, params = {}, timeoutMs = 15000) {
  return new Promise((resolve) => {
    const id = ++seq;
    const timer = setTimeout(() => {
      pending.delete(id);
      log(`TIMEOUT ${method}`);
      resolve({ timedOut: true });
    }, timeoutMs);
    pending.set(id, (m) => {
      clearTimeout(timer);
      resolve(m);
    });
    ws.send(JSON.stringify({ id, method, params }));
  });
}

await new Promise((r) => ws.addEventListener('open', r, { once: true }));
log('ws open');
for (const m of ['Runtime.enable', 'Log.enable', 'Page.enable', 'Network.enable']) {
  const r = await send(m);
  log(m, r.timedOut ? 'TIMEOUT' : 'ok');
}
log('bringToFront', (await send('Page.bringToFront')).timedOut ? 'TIMEOUT' : 'ok');

const nav = await send('Page.navigate', { url });
log('navigate', nav.timedOut ? 'TIMEOUT' : JSON.stringify(nav.result || {}).slice(0, 120));

await new Promise((r) => setTimeout(r, waitMs));

const loc = await send('Runtime.evaluate', { expression: 'location.href', returnByValue: true }, 8000);
log('location =', loc.result?.result?.value ?? JSON.stringify(loc).slice(0, 200));

const canvas = await send(
  'Runtime.evaluate',
  { expression: 'document.querySelectorAll("canvas").length + " canvas, " + document.body.innerText.slice(0,200)', returnByValue: true },
  8000,
);
log('dom =', canvas.result?.result?.value ?? JSON.stringify(canvas).slice(0, 200));

const shot = await send('Page.captureScreenshot', { format: 'png' }, 25000);
if (shot.result?.data) {
  const out = process.argv[5] || 'H:\\DSH workspace\\_build\\probe.png';
  fs.writeFileSync(out, Buffer.from(shot.result.data, 'base64'));
  log('screenshot saved', out, shot.result.data.length, 'b64 chars');
} else {
  log('screenshot FAILED', JSON.stringify(shot).slice(0, 300));
}

log('event kinds seen:', [...new Set(events)].join(','));
ws.close();
process.exit(0);
