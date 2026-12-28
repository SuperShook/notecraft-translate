// 诊断 Flutter 引导：看 flutter 引擎到底停在哪一步。
// 用法: node tools/cdp_boot.mjs <端口> <URL> <等待毫秒>
import fs from 'node:fs';

const [port, url, waitArg] = process.argv.slice(2);
const waitMs = Number(waitArg || 12000);

const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
const pages = list.filter((t) => t.type === 'page' && t.webSocketDebuggerUrl);
const ws = new WebSocket(pages[0].webSocketDebuggerUrl);
let seq = 0;
const pending = new Map();
const netFail = [];
const netAll = [];

ws.addEventListener('message', (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) {
    pending.get(m.id)(m);
    pending.delete(m.id);
    return;
  }
  if (m.method === 'Network.loadingFailed') {
    netFail.push(`${m.params.type} ${m.params.errorText} ${(m.params.blockedReason ?? '')}`);
  }
  if (m.method === 'Network.requestWillBeSent') {
    netAll.push(m.params.request.url.slice(0, 110));
  }
  if (m.method === 'Network.responseReceived') {
    netAll.push(`  <- ${m.params.response.status} ${m.params.response.url.slice(0, 100)}`);
  }
});

function send(method, params = {}, timeoutMs = 10000) {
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
for (const m of ['Network.enable', 'Page.enable']) await send(m);

await send('Page.addScriptToEvaluateOnNewDocument', {
  source: `window.__err=[];window.addEventListener('error',e=>window.__err.push('ERR '+e.message));window.addEventListener('unhandledrejection',e=>window.__err.push('REJ '+e.reason));`,
});

await send('Page.navigate', { url }, 20000);
await new Promise((r) => setTimeout(r, waitMs));

const probe = await send('Runtime.evaluate', {
  expression: `JSON.stringify({
    href: location.href,
    err: (window.__err||[]).slice(0,8),
    flt: document.querySelectorAll('flt-glass-pane, flt-scene-host, flutter-view').length,
    canvas: document.querySelectorAll('canvas').length,
    scripts: [...document.querySelectorAll('script')].map(s=>s.src.split('/').pop()),
    flutterKeys: window._flutter ? Object.keys(window._flutter) : null,
    flutterBuild: window._flutter && window._flutter.buildConfig ? window._flutter.buildConfig : null,
  })`,
  returnByValue: true,
}, 12000);

console.log('probe:', probe.result?.result?.value ?? JSON.stringify(probe).slice(0, 400));
console.log('\n--- 网络失败 ---');
console.log(netFail.length ? [...new Set(netFail)].join('\n') : '(无)');
console.log('\n--- 网络请求(去重后, 最多40) ---');
console.log([...new Set(netAll)].slice(0, 40).join('\n'));
ws.close();
process.exit(0);
