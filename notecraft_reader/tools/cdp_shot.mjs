// Notecraft 可视化验证工具
// 用法: node cdp_shot.mjs <调试端口> <URL> <真实等待毫秒> <输出png> [宽x高]
//
// 为什么要它：普通 --screenshot 配合 --virtual-time-budget 会把定时器快进，
// 导致 wasm / worker 这类真实异步加载来不及完成（PDF 就渲染不出来）。
// 这里用 CDP 连接浏览器，真实等待之后再截图，并把页面控制台日志带回来。
//
// 两个踩过的坑（都会让截图「看起来没生效」）：
//   1. 浏览器里可能同时开着好几个标签页，/json/list 的**顺序会变**；
//      抓到后台标签页时，rAF 被浏览器节流 → Flutter 的 canvas 根本不重绘，
//      截出来是上一帧的旧内容。所以这里必须选定目标并 bringToFront。
//   2. 想验证响应式断点就得真正改视口，不能只靠 --window-size（那是启动参数，
//      而且多个标签页共用）。这里用 Emulation.setDeviceMetricsOverride 精确指定。
//
// 宽x高 省略时用浏览器当前视口。
import fs from 'node:fs';

const [port, url, waitArg, out, sizeArg] = process.argv.slice(2);
const waitMs = Number(waitArg || 15000);
const size = sizeArg ? sizeArg.split('x').map(Number) : null;

async function pageTargets() {
  for (let i = 0; i < 60; i++) {
    try {
      const res = await fetch(`http://127.0.0.1:${port}/json/list`);
      const list = await res.json();
      const pages = list.filter((t) => t.type === 'page' && t.webSocketDebuggerUrl);
      const real = pages.filter((t) => !t.url.startsWith('about:'));
      if (real.length || pages.length) return real.length ? real : pages;
    } catch {
      // 浏览器还没起来，继续等
    }
    await new Promise((r) => setTimeout(r, 500));
  }
  throw new Error(`CDP 连不上 127.0.0.1:${port}`);
}

// 优先复用「已经停在本项目」的那个标签页，避免把 about:blank 留成常驻后台页
const candidates = await pageTargets();
const host = new URL(url).host;
const page =
  candidates.find((t) => t.url.includes(host)) || candidates[candidates.length - 1];

const ws = new WebSocket(page.webSocketDebuggerUrl);
const logs = [];
let seq = 0;
const pending = new Map();

ws.addEventListener('message', (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) {
    pending.get(msg.id)(msg);
    pending.delete(msg.id);
    return;
  }
  if (msg.method === 'Runtime.consoleAPICalled') {
    const text = (msg.params.args || [])
      .map((a) => a.value ?? a.description ?? a.type ?? '')
      .join(' ');
    logs.push(`[console.${msg.params.type}] ${text}`);
  } else if (msg.method === 'Log.entryAdded') {
    logs.push(`[log.${msg.params.entry.level}] ${msg.params.entry.text}`);
  } else if (msg.method === 'Runtime.exceptionThrown') {
    const d = msg.params.exceptionDetails || {};
    logs.push(`[exception] ${d.exception?.description || d.text}`);
  }
});

function send(method, params = {}) {
  return new Promise((resolve) => {
    const id = ++seq;
    pending.set(id, resolve);
    ws.send(JSON.stringify({ id, method, params }));
  });
}

await new Promise((r) => ws.addEventListener('open', r, { once: true }));
await send('Runtime.enable');
await send('Log.enable');
await send('Page.enable');
// 关键：把目标标签页提到前台，否则后台页不重绘
await send('Page.bringToFront');
if (size) {
  await send('Emulation.setDeviceMetricsOverride', {
    width: size[0],
    height: size[1],
    deviceScaleFactor: 1,
    mobile: size[0] < 720,
  });
}
await send('Page.navigate', { url });
await new Promise((r) => setTimeout(r, waitMs));

// 复查一次：确认真的停在目标网址上（不然截图就是白拍）
const loc = await send('Runtime.evaluate', {
  expression: 'location.href',
  returnByValue: true,
});
const landed = loc.result?.result?.value ?? '';
const ok = landed === url;

const shot = await send('Page.captureScreenshot', { format: 'png' });
if (shot.result?.data) {
  fs.writeFileSync(out, Buffer.from(shot.result.data, 'base64'));
  const meta = size ? ` ${size[0]}x${size[1]}` : '';
  console.log(`saved ${out}${meta}${ok ? '' : `  ⚠ 实际停在 ${landed}`}`);
} else {
  console.log('截图失败: ' + JSON.stringify(shot).slice(0, 300));
}

console.log('--- 页面控制台（最多 40 条）---');
for (const line of logs.slice(0, 40)) console.log(line);
ws.close();
process.exit(0);
