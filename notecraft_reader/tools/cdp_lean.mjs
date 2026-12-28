// 精简诊断：不调 Runtime.enable / Log.enable（这两个在本机无头浏览器上恒超时），
// 改成「注入错误钩子 + Runtime.evaluate 轮询」。
// 用法: node tools/cdp_lean.mjs <端口> <URL> <等待毫秒> <输出png>
import fs from 'node:fs';

const [port, url, waitArg, out] = process.argv.slice(2);
const waitMs = Number(waitArg || 10000);
const t0 = Date.now();
const log = (...a) => console.log(`[${String(Date.now() - t0).padStart(6)}ms]`, ...a);

const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
const pages = list.filter((t) => t.type === 'page' && t.webSocketDebuggerUrl);
log('targets:', pages.map((p) => p.url).join(' | '));
const ws = new WebSocket(pages[0].webSocketDebuggerUrl);
let seq = 0;
const pending = new Map();

ws.addEventListener('message', (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) {
    pending.get(m.id)(m);
    pending.delete(m.id);
  }
});

function send(method, params = {}, timeoutMs = 8000) {
  return new Promise((resolve) => {
    const id = ++seq;
    const timer = setTimeout(() => {
      pending.delete(id);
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

// 关键：在文档开始前就把错误钩子装上，否则首帧的异常抓不到。
const hook = await send('Page.addScriptToEvaluateOnNewDocument', {
  source: `window.__err=[];window.addEventListener('error',e=>window.__err.push('ERROR '+e.message));window.addEventListener('unhandledrejection',e=>window.__err.push('REJECT '+e.reason));`,
});
log('hook', hook.timedOut ? 'TIMEOUT' : 'ok');

const nav = await send('Page.navigate', { url }, 20000);
log('navigate', nav.timedOut ? 'TIMEOUT' : JSON.stringify(nav.result || {}).slice(0, 100));

await new Promise((r) => setTimeout(r, waitMs));

const r = await send('Runtime.evaluate', {
  expression: `JSON.stringify({
    href: location.href,
    canvas: document.querySelectorAll('canvas').length,
    flutter: typeof window._flutter,
    err: (window.__err||[]).slice(0,5),
    body: document.body.innerText.slice(0,150)
  })`,
  returnByValue: true,
}, 12000);
log('probe =', r.result?.result?.value ?? JSON.stringify(r).slice(0, 300));

const shot = await send('Page.captureScreenshot', { format: 'png' }, 25000);
if (shot.result?.data) {
  fs.writeFileSync(out, Buffer.from(shot.result.data, 'base64'));
  log('saved', out);
} else {
  log('screenshot FAILED', JSON.stringify(shot).slice(0, 200));
}
ws.close();
process.exit(0);
