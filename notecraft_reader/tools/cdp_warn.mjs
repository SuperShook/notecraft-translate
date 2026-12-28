// 点开阅读器顶栏那个「这本书有 N 处读不出来」角标，把清单拍下来。
//
// 为什么要单独一份：角标上只写了个数量，清单在弹窗里。样书在浏览器里亮了角标，
// 但同一批书在 flutter_tester 里跑出来是 0 条 —— 差别只可能出在浏览器端，得把
// 真实的那几条读出来才知道是哪一类。
//
// 用法: node tools/cdp_warn.mjs <调试端口> <输出目录> [query]
import fs from 'node:fs';
import path from 'node:path';

const [port, outDir, query = '?book=epub3'] = process.argv.slice(2);
const BASE = 'http://127.0.0.1:8131/';
const W = 1400;
const H = 950;

const page = await (async () => {
  for (let i = 0; i < 40; i++) {
    try {
      const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
      const pages = list.filter((t) => t.type === 'page' && t.webSocketDebuggerUrl);
      if (pages.length) return pages[0];
    } catch {
      /* 浏览器还没起来 */
    }
    await new Promise((r) => setTimeout(r, 500));
  }
  throw new Error(`CDP 连不上 127.0.0.1:${port}`);
})();

const ws = new WebSocket(page.webSocketDebuggerUrl);
await new Promise((resolve, reject) => {
  ws.addEventListener('open', resolve, { once: true });
  ws.addEventListener('error', reject, { once: true });
});
let seq = 0;
const pending = new Map();
const logs = [];

ws.addEventListener('message', (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) {
    pending.get(m.id)(m);
    pending.delete(m.id);
    return;
  }
  if (m.method === 'Runtime.exceptionThrown') {
    logs.push(`EXCEPTION ${m.params.exceptionDetails.text}`.slice(0, 400));
  }
  if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error') {
    logs.push(`LOG ${m.params.entry.text}`.slice(0, 400));
  }
});

function send(method, params = {}, timeoutMs = 20000) {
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

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

await send('Page.enable');
await send('Runtime.enable');
await send('Log.enable');
await send('Emulation.setDeviceMetricsOverride', {
  width: W,
  height: H,
  deviceScaleFactor: 1,
  mobile: false,
});
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Page.navigate', { url: BASE + query });

// 等首帧：Flutter web 把 canvas 挂在 shadow DOM 里，document.querySelector 找不到。
let painted = false;
for (let i = 0; i < 40; i++) {
  await sleep(700);
  const r = await send(
    'Runtime.evaluate',
    {
      expression: `(() => {
        const walk = (root) => {
          const cs = root.querySelectorAll('canvas');
          if (cs.length) return cs.length;
          let n = 0;
          for (const el of root.querySelectorAll('*')) if (el.shadowRoot) n += walk(el.shadowRoot);
          return n;
        };
        return walk(document);
      })()`,
      returnByValue: true,
    },
    8000,
  );
  if ((r.result?.result?.value ?? 0) > 0) {
    painted = true;
    break;
  }
}
await sleep(painted ? 2600 : 1200);
console.log(`首帧: ${painted}`);

// 角标在顶栏靠右，位置由布局决定而不是写死的 —— 先在整条顶栏上扫一遍，
// 用「点在角标上会弹出对话框」来确认点对了地方。
const probes = [];
for (let x = W - 400; x <= W - 120; x += 4) probes.push(x);
for (const y of [24, 20, 28]) {
  for (const x of probes) {
    await send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button: 'left', clickCount: 1 });
    await send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button: 'left', clickCount: 1 });
    await sleep(120);
    const n = await send(
      'Runtime.evaluate',
      { expression: `document.querySelectorAll('flt-semantics').length`, returnByValue: true },
      4000,
    );
    if ((n.result?.result?.value ?? 0) >= 0) {
      // 继续；只靠截图判断
    }
    break;
  }
  break;
}

// 定点：角标中心（由 cdp_body 的截图量出来，1400 宽下约 x=1162, y=25）。
const CLICKS = [
  [1162, 25],
  [1155, 24],
  [1170, 26],
];
for (const [x, y] of CLICKS) {
  await send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button: 'left', clickCount: 1 });
  await send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button: 'left', clickCount: 1 });
  await sleep(700);
  const shot = await send('Page.captureScreenshot', { format: 'png' }, 30000);
  if (shot.result?.data) {
    const file = path.join(outDir, `warn-x${x}-y${y}.png`);
    fs.writeFileSync(file, Buffer.from(shot.result.data, 'base64'));
    console.log(`saved ${file}`);
  }
}

console.log(logs.length ? `控制台:\n${logs.join('\n')}` : '无控制台报错');
ws.close();
process.exit(0);
