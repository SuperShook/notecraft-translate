// 定点单张截图：可以指定窗口尺寸，用来复现用户报告的具体画面。
//
//   node cdp_one.mjs <调试端口> <输出png> <url> [宽] [高]
//
// 与 cdp_pages.mjs 的区别：那个按脚本里写死的尺寸批量拍，这个允许任意尺寸，
// 因为「排版对不对」和窗口宽度强相关，用户报的画面往往是在某个特定宽度下出现的。
import fs from 'node:fs';

const [port, out, url, wArg, hArg] = process.argv.slice(2);
if (!port || !out || !url) {
  console.error('用法: node cdp_one.mjs <端口> <输出png> <url> [宽] [高]');
  process.exit(1);
}
const W = Number(wArg || 1400);
const H = Number(hArg || 950);

const res = await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' });
const tab = await res.json();
const ws = new WebSocket(tab.webSocketDebuggerUrl);

let seq = 0;
const waiting = new Map();
const send = (method, params = {}) =>
  new Promise((resolve, reject) => {
    const id = ++seq;
    waiting.set(id, { resolve, reject });
    ws.send(JSON.stringify({ id, method, params }));
  });

ws.addEventListener('message', (e) => {
  const m = JSON.parse(e.data);
  if (m.id && waiting.has(m.id)) {
    const { resolve, reject } = waiting.get(m.id);
    waiting.delete(m.id);
    m.error ? reject(new Error(JSON.stringify(m.error))) : resolve(m.result);
  }
});
await new Promise((r) => ws.addEventListener('open', r));

await send('Page.enable');
await send('Network.enable');
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Network.setBypassServiceWorker', { bypass: true });
await send('Emulation.setDeviceMetricsOverride', {
  width: W,
  height: H,
  deviceScaleFactor: 1,
  mobile: false,
});
await send('Page.navigate', { url });

// 稳定判据：连续三次截图字节相同才算排完版。真书排一次要好几秒，
// 固定等待会拍到「正在排版…」那一屏。
let last = '';
let stable = 0;
for (let i = 0; i < 120; i++) {
  await new Promise((r) => setTimeout(r, 600));
  const { data } = await send('Page.captureScreenshot', { format: 'png' });
  if (data === last) {
    stable++;
    if (stable >= 3) break;
  } else {
    stable = 0;
    last = data;
  }
}

fs.writeFileSync(out, Buffer.from(last, 'base64'));
console.log(`saved ${out} ${W}x${H}`);
ws.close();
process.exit(0);
