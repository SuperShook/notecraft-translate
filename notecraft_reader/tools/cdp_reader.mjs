// 阅读器验收截图：连上无头浏览器，逐张「格式 × 参数」拍，并抓控制台报错。
//
// 用法: node tools/cdp_reader.mjs <端口> <输出目录>
//
// 为什么不用 cdp_batch.mjs：那个是给书架 demo 写的（假设首页是
// demo_startup_main）。阅读器入口是 lib/reader_main.dart，参数也完全不同，
// 混在一起改容易把已经验过的书架截图路径弄坏，所以单独一份。
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const [port, outDir] = process.argv.slice(2);
const BASE = 'http://127.0.0.1:8131/';

// [文件名, 宽, 高, query]
const SHOTS = [
  ['r-01-epub3-single.png', 1400, 950, '?book=epub3'],
  ['r-02-epub3-dark.png', 1400, 950, '?book=epub3&theme=dark'],
  ['r-03-epub3-spread.png', 1400, 950, '?book=epub3&layout=spread'],
  ['r-04-epub3-scroll.png', 1400, 950, '?book=epub3&layout=scroll'],
  ['r-05-epub3-big.png', 1400, 950, '?book=epub3&size=26'],
  ['r-06-epub3-width.png', 1400, 950, '?book=epub3&fit=width'],
  ['r-07-epub2.png', 1400, 950, '?book=epub2'],
  ['r-08-mixed.png', 1400, 950, '?book=mixed'],
  ['r-09-pdf.png', 1400, 950, '?book=pdf'],
  ['r-10-pdf-dark.png', 1400, 950, '?book=pdf&theme=dark'],
  ['r-11-pdf-spread.png', 1400, 950, '?book=pdf&layout=spread'],
  ['r-12-pdf-scroll.png', 1400, 950, '?book=pdf&layout=scroll'],
  ['r-13-pdf-mid.png', 1400, 950, '?book=pdf&page=12'],
  ['r-14-epub3-mid.png', 1400, 950, '?book=epub3&page=8'],
  ['r-15-broken.png', 1400, 950, '?book=broken'],
  ['r-16-missing.png', 1400, 950, '?book=missing'],
  ['r-17-epub3-phone.png', 390, 844, '?book=epub3'],
  ['r-18-pdf-phone.png', 390, 844, '?book=pdf'],
  ['r-19-epub3-tab.png', 900, 1100, '?book=epub3'],
  ['r-20-pdf-tab.png', 900, 1100, '?book=pdf'],
  // 目录面板：两种格式各一张，证明同一个控件把两边的目录都读出来了
  // （EPUB 走 nav/NCX，PDF 走 /Outlines）。
  ['r-21-toc-epub3.png', 1400, 950, '?book=epub3&toc=1'],
  ['r-22-toc-pdf.png', 1400, 950, '?book=pdf&toc=1'],
];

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
let seq = 0;
const pending = new Map();
/** 每次导航累积的报错，拍完这张图就清空 —— 报错必须能对上具体是哪张图。 */
let logs = [];

ws.addEventListener('message', (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) {
    pending.get(m.id)(m);
    pending.delete(m.id);
    return;
  }
  if (m.method === 'Runtime.exceptionThrown') {
    const d = m.params.exceptionDetails;
    logs.push(`EXCEPTION ${d.text} ${d.exception?.description ?? ''}`.slice(0, 500));
  }
  if (m.method === 'Runtime.consoleAPICalled' && ['error', 'warning'].includes(m.params.type)) {
    logs.push(`CONSOLE.${m.params.type} ${m.params.args.map((a) => a.value ?? a.description ?? '').join(' ')}`.slice(0, 500));
  }
  if (m.method === 'Log.entryAdded' && ['error', 'warning'].includes(m.params.entry.level)) {
    logs.push(`LOG.${m.params.entry.level} ${m.params.entry.text}`.slice(0, 500));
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

await new Promise((r) => ws.addEventListener('open', r, { once: true }));
for (const m of ['Runtime.enable', 'Log.enable', 'Page.enable', 'Network.enable']) await send(m);

// ★ 必须关掉 HTTP 缓存与服务 worker。
//
// `flutter build web --release` 会生成 flutter_service_worker.js，它把 assets/
// 下的静态资源（包括我们的 EPUB 样张）缓存起来。样张改了、重新 build 了，浏览器
// 仍然从 service worker 里拿旧的那一份 —— 表现是截图字节级完全不变，看起来像
// 改的代码没生效。JS 那边不容易察觉（bootstrap 会自己带版本号），但 PDF/EPUB
// 资产会老老实实被缓存住。
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Network.setBypassServiceWorker', { bypass: true });

await send('Emulation.setDeviceMetricsOverride', { width: 1400, height: 950, deviceScaleFactor: 1, mobile: false });

fs.mkdirSync(outDir, { recursive: true });
const hashes = new Map();
const report = [];

for (const [name, w, h, query] of SHOTS) {
  logs = [];
  await send('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile: false });
  await send('Page.navigate', { url: BASE + query });

  // Flutter 首帧是异步的，且 EPUB 还要解析 + 排版，光 sleep 定不准。
  //
  // 注意 canvas 探针必须**穿透 shadow DOM**：Flutter web 把 <canvas> 放在
  // flutter-view 的 shadow root 里，document.querySelectorAll("canvas") 一个
  // 都数不到。早期版本就是这么写的，于是每张图都白等满 60 轮（24 秒）。
  let ok = false;
  for (let i = 0; i < 60; i++) {
    await new Promise((r) => setTimeout(r, 250));
    const r = await send('Runtime.evaluate', {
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
    }, 8000);
    if ((r.result?.result?.value ?? 0) > 0) {
      ok = true;
      break;
    }
  }
  await new Promise((r) => setTimeout(r, ok ? 2600 : 1200));

  const shot = await send('Page.captureScreenshot', { format: 'png' }, 30000);
  const file = path.join(outDir, name);
  let bytes = 0;
  let hash = '';
  if (shot.result?.data) {
    const buf = Buffer.from(shot.result.data, 'base64');
    fs.writeFileSync(file, buf);
    bytes = buf.length;
    hash = crypto.createHash('sha1').update(buf).digest('hex').slice(0, 12);
  }
  hashes.set(hash, [...(hashes.get(hash) ?? []), name]);
  report.push({ name, query, canvas: ok, bytes, hash, logs: [...new Set(logs)].slice(0, 4) });
}

ws.close();

console.log('文件'.padEnd(30), 'canvas', 'bytes'.padStart(8), 'sha1');
for (const r of report) {
  console.log(r.name.padEnd(30), String(r.canvas).padEnd(6), String(r.bytes).padStart(8), r.hash);
}
const dup = [...hashes.entries()].filter(([, v]) => v.length > 1);
console.log(dup.length ? `\n!! 重复画面: ${dup.map(([k, v]) => `${k} -> ${v.join(', ')}`).join(' | ')}` : '\n所有画面互不相同');
const withLogs = report.filter((r) => r.logs.length);
console.log(withLogs.length ? `\n!! 有报错:\n${withLogs.map((r) => `  ${r.name}\n    ${r.logs.join('\n    ')}`).join('\n')}` : '\n无控制台报错');
process.exit(0);
