// 量坐标用的探针：每个点都重新载入页面再点，避免上一次点开的弹层污染下一次。
//
// 基线在「已经悬停到目标点上」之后取 —— 书行悬停会浮出行尾按钮，
// 拿「没悬停」的帧当基线的话，任何坐标都会报「有变化」，分不出是悬停还是真点开了东西。
//
// 用法: node tools/probe_grid.mjs <端口> <query> "x,y,button;x,y,button;..."
import crypto from 'node:crypto';

const [port, query, spec] = process.argv.slice(2);
const BASE = 'http://127.0.0.1:8131';

const points = spec.split(';').map((s) => {
  const [x, y, btn] = s.split(',');
  return { x: Number(x), y: Number(y), btn: btn || 'left' };
});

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
  return crypto
    .createHash('md5')
    .update(Buffer.from(s.result.data, 'base64'))
    .digest('hex')
    .slice(0, 10);
};

for (const { x, y, btn } of points) {
  // 每个点都重载 —— 上一点点开的菜单/弹窗会一直挂着，污染后面的判断
  await send('Page.navigate', { url: BASE + query });
  await new Promise((r) => setTimeout(r, 3400));

  // 先把鼠标挪到角落清掉悬停态，再悬停到目标点，等悬停样式稳定后取基线
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: 5, y: 995, button: 'none', buttons: 0 });
  await new Promise((r) => setTimeout(r, 350));
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y, button: 'none', buttons: 0 });
  await new Promise((r) => setTimeout(r, 650));
  const before = await hashOf();

  const buttons = btn === 'right' ? 2 : 1;
  await send('Input.dispatchMouseEvent', {
    type: 'mousePressed',
    x,
    y,
    button: btn,
    buttons,
    clickCount: 1,
  });
  await new Promise((r) => setTimeout(r, 90));
  await send('Input.dispatchMouseEvent', {
    type: 'mouseReleased',
    x,
    y,
    button: btn,
    buttons: 0,
    clickCount: 1,
  });
  await new Promise((r) => setTimeout(r, 1000));
  const after = await hashOf();

  console.log(
    `${btn.padEnd(5)} (${String(x).padStart(4)},${String(y).padStart(4)})  ` +
      `悬停 ${before} → 点击后 ${after}  ${before === after ? '无变化 ✗' : '弹出了东西 ✓'}`,
  );
}

ws.close();
process.exit(0);
