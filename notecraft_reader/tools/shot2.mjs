// 带超时的截图工具（cdp_shot.mjs 的加固版）
//
// 为什么另写一个：cdp_shot.mjs 的 `send()` 只等匹配 id 的回复，没有超时。
// 一旦某个 CDP 调用（典型是 Page.captureScreenshot）不返回，整个脚本就永远挂着，
// 而且看不到卡在哪一步。这里给每个调用加超时，并把每一步的耗时打出来。
//
// 用法: node shot2.mjs <端口> <URL> <等待毫秒> <输出png> [宽x高]
import fs from 'node:fs';

const [port, url, waitArg, out, sizeArg] = process.argv.slice(2);
const waitMs = Number(waitArg || 15000);
const size = sizeArg ? sizeArg.split('x').map(Number) : null;
const t0 = Date.now();
const log = (m) => console.log(`[${((Date.now() - t0) / 1000).toFixed(1)}s] ${m}`);

const res = await fetch(`http://127.0.0.1:${port}/json/list`);
const list = await res.json();
const pages = list.filter((t) => t.type === 'page' && t.webSocketDebuggerUrl);
if (!pages.length) throw new Error('没有可用的 page target');
const page = pages[0];
log(`target: ${page.url}`);

const ws = new WebSocket(page.webSocketDebuggerUrl);
const pending = new Map();
let seq = 0;
const logs = [];

ws.addEventListener('message', (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) {
    pending.get(msg.id)(msg);
    pending.delete(msg.id);
    return;
  }
  if (msg.method === 'Runtime.consoleAPICalled') {
    logs.push(`[console.${msg.params.type}] ` + (msg.params.args || []).map((a) => a.value ?? a.description ?? '').join(' '));
  } else if (msg.method === 'Runtime.exceptionThrown') {
    logs.push('[exception] ' + (msg.params.exceptionDetails?.exception?.description || msg.params.exceptionDetails?.text));
  }
});

function send(method, params = {}, timeoutMs = 20000) {
  return new Promise((resolve) => {
    const id = ++seq;
    const timer = setTimeout(() => {
      pending.delete(id);
      resolve({ __timeout: true, method });
    }, timeoutMs);
    pending.set(id, (m) => {
      clearTimeout(timer);
      resolve(m);
    });
    ws.send(JSON.stringify({ id, method, params }));
  });
}

await new Promise((r, j) => {
  ws.addEventListener('open', r, { once: true });
  ws.addEventListener('error', j, { once: true });
});
log('ws open');

await send('Runtime.enable');
await send('Log.enable');
await send('Page.enable');
await send('Page.bringToFront');
if (size) {
  await send('Emulation.setDeviceMetricsOverride', {
    width: size[0], height: size[1], deviceScaleFactor: 1, mobile: size[0] < 720,
  });
}
log('navigate');
await send('Page.navigate', { url });
await new Promise((r) => setTimeout(r, waitMs));
log(`waited ${waitMs}ms`);

const loc = await send('Runtime.evaluate', { expression: 'location.href', returnByValue: true });
log('href = ' + (loc.result?.result?.value ?? '(未知)'));

log('capture...');
const shot = await send('Page.captureScreenshot', { format: 'png' }, 60000);
if (shot.__timeout) {
  log('❌ captureScreenshot 超时');
} else if (shot.result?.data) {
  fs.writeFileSync(out, Buffer.from(shot.result.data, 'base64'));
  log(`saved ${out} (${fs.statSync(out).size} bytes)`);
} else {
  log('❌ ' + JSON.stringify(shot).slice(0, 300));
}

for (const line of logs.slice(0, 30)) console.log(line);
ws.close();
process.exit(0);
