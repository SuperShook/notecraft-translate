// Notecraft 批量截图：一次连上无头浏览器，按「设备 × 断点 × 参数」逐张拍。
//
// 用法: node cdp_batch.mjs <调试端口> <输出目录>
//
// 为什么批量而不是每张起一次浏览器：
//   1. 每次起 Chrome 都要重跑 crashpad/GPU 初始化，慢且容易在受限期折戟；
//   2. 断点必须用 Emulation.setDeviceMetricsOverride 真正改视口
//      （--window-size 是启动参数，多标签页共用，拍不准三端）。
//
// 两个踩过的坑（见 cdp_shot.mjs 的注释，这里原样保留）：
//   * 抓到后台标签页时 rAF 被节流 → canvas 不重绘 → 截出上一帧，所以先 bringToFront；
//   * Flutter 首帧是异步的，必须轮询等它真的画出来，不能只 sleep。
import fs from 'node:fs';
import crypto from 'node:crypto';
import path from 'node:path';

const [port, outDir] = process.argv.slice(2);
const BASE = 'http://127.0.0.1:8131';

// [文件名, 宽, 高, query]
const SHOTS = [
  // ── 桌面 expanded ≥1100 ──────────────────────────────────────
  ['desk-03-开始页.png', 1600, 1000, '?area=start'],
  ['desk-03-书架-上文件夹下书-网格视图.png', 1600, 1000, '?area=shelf'],
  ['desk-03-书架-上书下文件夹-两行互换.png', 1600, 1000, '?area=shelf&order=books'],
  ['desk-03-书架-选中文件夹后下行只显示该书.png', 1600, 1000, '?area=shelf&folder=physics'],
  ['desk-03-书架-尚未归纳的书.png', 1600, 1000, '?area=shelf&folder=inbox'],
  ['desk-03-书架-书本列表视图.png', 1600, 1000, '?area=shelf&view=list'],
  ['desk-03-书架-文件夹列表视图.png', 1600, 1000, '?area=shelf&fview=list'],
  ['desk-03-书架-文件夹行伪全屏.png', 1600, 1000, '?area=shelf&focus=folders'],
  ['desk-03-书架-书本行伪全屏.png', 1600, 1000, '?area=shelf&focus=books'],
  ['desk-03-书架-深色.png', 1600, 1000, '?area=shelf&theme=dark'],
  ['desk-03-工作区.png', 1600, 1000, '?area=workspace'],
  ['desk-03-复习卡片.png', 1600, 1000, '?area=review'],
  // ── 平板 medium 720–1100 ────────────────────────────────────
  ['tab-03-书架-双行.png', 900, 1200, '?area=shelf'],
  ['tab-03-书架-书本列表视图.png', 900, 1200, '?area=shelf&view=list'],
  ['tab-03-工作区.png', 900, 1200, '?area=workspace'],
  // ── 手机 compact <720 ───────────────────────────────────────
  ['phone-03-书架-上文件夹下书.png', 390, 844, '?area=shelf'],
  ['phone-03-书架-上书下文件夹.png', 390, 844, '?area=shelf&order=books'],
  ['phone-03-工作区.png', 390, 844, '?area=workspace'],
  ['phone-03-复习卡片.png', 390, 844, '?area=review'],
];

const ws0 = await (async () => {
  for (let i = 0; i < 60; i++) {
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

const ws = new WebSocket(ws0.webSocketDebuggerUrl);
const errors = [];
let seq = 0;
const pending = new Map();

ws.addEventListener('message', (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) {
    pending.get(m.id)(m);
    pending.delete(m.id);
    return;
  }
  if (m.method === 'Runtime.exceptionThrown') {
    const d = m.params.exceptionDetails || {};
    errors.push(`[exception] ${(d.exception?.description || d.text || '').slice(0, 220)}`);
  } else if (m.method === 'Log.entryAdded') {
    const e = m.params.entry;
    if (e.level === 'error') errors.push(`[log.error] ${e.text.slice(0, 220)}`);
  }
});

const send = (method, params = {}) =>
  new Promise((resolve) => {
    const id = ++seq;
    pending.set(id, resolve);
    ws.send(JSON.stringify({ id, method, params }));
  });

await new Promise((r) => ws.addEventListener('open', r, { once: true }));
await send('Page.enable');
await send('Runtime.enable');
await send('Log.enable');
await send('Page.bringToFront');

// 等 Flutter 真的画出第一帧。
// 注意：Flutter web 把 canvas 挂在 shadow DOM 里，document.querySelector('canvas')
// 永远找不到，必须穿透 shadow root 递归找（否则每张都白等到超时）。
async function waitForPaint(ms) {
  const probe = `(function(){
    function find(root, sel, depth) {
      if (depth > 8) return null;
      const hit = root.querySelector(sel);
      if (hit) return hit;
      for (const el of root.querySelectorAll('*')) {
        if (el.shadowRoot) { const r = find(el.shadowRoot, sel, depth + 1); if (r) return r; }
      }
      return null;
    }
    return !!find(document, 'canvas', 0) || !!find(document, 'flt-glass-pane', 0);
  })()`;
  const deadline = Date.now() + ms;
  while (Date.now() < deadline) {
    const r = await send('Runtime.evaluate', { expression: probe, returnByValue: true });
    if (r.result?.result?.value === true) return true;
    await new Promise((x) => setTimeout(x, 300));
  }
  return false;
}

fs.mkdirSync(outDir, { recursive: true });
const report = [];

for (const [name, w, h, query] of SHOTS) {
  const url = BASE + query;
  const before = errors.length;
  await send('Emulation.setDeviceMetricsOverride', {
    width: w,
    height: h,
    deviceScaleFactor: 1,
    mobile: w < 720,
  });
  await send('Page.navigate', { url });
  const painted = await waitForPaint(20000);
  // 让 AnimatedSwitcher 的 260ms 淡入和图表绘制收尾
  await new Promise((x) => setTimeout(x, 900));

  const shot = await send('Page.captureScreenshot', { format: 'png' });
  const file = path.join(outDir, name);
  let hash = 'NO-DATA';
  if (shot.result?.data) {
    const buf = Buffer.from(shot.result.data, 'base64');
    fs.writeFileSync(file, buf);
    hash = crypto.createHash('md5').update(buf).digest('hex').slice(0, 10);
  }
  report.push({
    name,
    ok: !!shot.result?.data,
    painted,
    kb: Math.round((shot.result?.data?.length || 0) * 0.75 / 1024),
    hash,
    newErrors: errors.slice(before),
  });
  console.log(
    `${shot.result?.data ? '✓' : '✗'} ${name}  ${w}x${h}  ${report.at(-1).kb}KB  ` +
      `${hash}${painted ? '' : '  ⚠未确认首帧'}` +
      (errors.length - before ? `  ⚠${errors.length - before} 条控制台错误` : ''),
  );
}

// 同一批里两张一模一样的图 = 至少一张没真正重绘
const seen = new Map();
for (const r of report) {
  if (seen.has(r.hash)) console.log(`⚠ 重复帧: ${r.name} 与 ${seen.get(r.hash)} 完全相同`);
  else seen.set(r.hash, r.name);
}

const major = errors.filter((e) => !/favicon|manifest|Download the Flutter/.test(e));
console.log(`\n==== 汇总 ====`);
console.log(`成功 ${report.filter((r) => r.ok).length}/${report.length}，唯一帧 ${seen.size}/${report.length}`);
console.log(`控制台错误 ${major.length} 条`);
for (const e of major.slice(0, 12)) console.log('  ' + e);
ws.close();
process.exit(0);
