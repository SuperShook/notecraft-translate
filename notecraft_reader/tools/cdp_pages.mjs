// 通用定点截图：按 "查询串|输出名" 逐条导航、截图、查重。
//
// 和 cdp_body.mjs 的区别：那个的清单是写死的「一遍拍完」，这个是随手点几页
// 用 —— 比如只想看「某一页的插图到底画出来没有」。
//
// 用法:
//   node tools/cdp_pages.mjs <调试端口> <输出目录> "?book=epub3&page=12|epub3-p12" ...
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const [port, outDir, ...specs] = process.argv.slice(2);
if (!specs.length) {
  console.error('用法: node cdp_pages.mjs <端口> <输出目录> "?query|name" ...');
  process.exit(2);
}
const BASE = 'http://127.0.0.1:8131/';
const W = 1400;
const H = 950;

const targets = await (async () => {
  for (let i = 0; i < 40; i++) {
    try {
      const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
      const pages = list.filter((t) => t.type === 'page' && t.webSocketDebuggerUrl);
      if (pages.length) return pages[0];
    } catch {
      /* 还没起来 */
    }
    await new Promise((r) => setTimeout(r, 500));
  }
  throw new Error(`CDP 连不上 127.0.0.1:${port}`);
})();

const ws = new WebSocket(targets.webSocketDebuggerUrl);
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
  if (m.method === 'Runtime.exceptionThrown') logs.push(`EXC ${m.params.exceptionDetails.text}`.slice(0, 300));
  if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error') {
    logs.push(`LOG ${m.params.entry.text}`.slice(0, 300));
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

async function waitPaint() {
  for (let i = 0; i < 30; i++) {
    await sleep(600);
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
    if ((r.result?.result?.value ?? 0) > 0) return true;
  }
  return false;
}

await send('Page.enable');
await send('Runtime.enable');
await send('Log.enable');
await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 1, mobile: false });
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Network.setBypassServiceWorker', { bypass: true });

const seen = new Map();
for (const spec of specs) {
  const [query, name] = spec.split('|');
  await send('Page.navigate', { url: BASE + query });
  const ok = await waitPaint();

  // 固定等 1.8 秒在自造样张上够用，在真书上一张 12KB 的「排版中…」就这么被拍下来了
  // —— 768 页的中文书排版要好几秒。改成「连续两次截出来一模一样」才算稳定。
  let buf = null;
  let prev = null;
  let stable = 0;
  const t0 = Date.now();
  while (Date.now() - t0 < 60000) {
    await sleep(700);
    const s = await send('Page.captureScreenshot', { format: 'png' }, 30000);
    if (!s.result?.data) continue;
    buf = Buffer.from(s.result.data, 'base64');
    const h = crypto.createHash('md5').update(buf).digest('hex');
    if (h === prev) {
      stable++;
      if (stable >= 2) break;
    } else {
      stable = 0;
      prev = h;
    }
  }
  if (!buf) {
    console.log(`${name}  失败`);
    continue;
  }

  const file = path.join(outDir, `${name}.png`);
  fs.writeFileSync(file, buf);
  const hash = crypto.createHash('md5').update(buf).digest('hex').slice(0, 12);
  const dup = seen.has(hash) ? seen.get(hash) : '';
  seen.set(hash, name);
  console.log(
    `${name.padEnd(28)} paint=${ok}  ${String(buf.length).padStart(8)}  ${hash}  ${Date.now() - t0}ms${dup ? `  重复于 ${dup}` : ''}`,
  );
}
console.log(logs.length ? `控制台:\n${logs.join('\n')}` : '无控制台报错');
ws.close();
process.exit(0);
