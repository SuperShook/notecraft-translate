// 一次性探针：在书架列表视图上按给定坐标点击，报告画面是否变化。
// 用法: node tools/probe_click.mjs <端口> <x> <y> <left|right> [query]
import crypto from 'node:crypto';

const [port, xs, ys, btn = 'left', query = '?area=shelf&view=list'] = process.argv.slice(2);
const x = Number(xs);
const y = Number(ys);
const BASE = 'http://127.0.0.1:8131';

const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
const page = list.find((t) => t.type === 'page' && t.webSocketDebuggerUrl);
const ws = new WebSocket(page.webSocketDebuggerUrl);
let seq = 0;
const pending = new Map();
ws.addEventListener('message', (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) {
    pending.get(m.id)(m);
    pending.delete(m.id);
  }
});
const send = (method, params = {}) =>
  new Promise((r) => {
    const id = ++seq;
    pending.set(id, r);
    ws.send(JSON.stringify({ id, method, params }));
  });

await new Promise((r) => ws.addEventListener('open', r, { once: true }));
await send('Page.enable');
await send('Runtime.enable');
await send('Network.enable');
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Network.setBypassServiceWorker', { bypass: true });
await send('Emulation.setDeviceMetricsOverride', {
  width: 1600,
  height: 1000,
  deviceScaleFactor: 1,
  mobile: false,
});

const hashOf = async () => {
  const s = await send('Page.captureScreenshot', { format: 'png' });
  return crypto.createHash('md5').update(Buffer.from(s.result.data, 'base64')).digest('hex').slice(0, 10);
};

await send('Page.navigate', { url: BASE + query });
await new Promise((r) => setTimeout(r, 3500));
const before = await hashOf();

const buttons = btn === 'right' ? 2 : 1;
await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y, button: 'none', buttons: 0 });
await new Promise((r) => setTimeout(r, 120));
await send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button: btn, buttons, clickCount: 1 });
await new Promise((r) => setTimeout(r, 80));
await send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button: btn, buttons: 0, clickCount: 1 });
await new Promise((r) => setTimeout(r, 900));
const after = await hashOf();

console.log(`${btn} (${x},${y})  before=${before}  after=${after}  ${before === after ? '无变化 ✗' : '有变化 ✓'}`);
ws.close();
process.exit(0);
