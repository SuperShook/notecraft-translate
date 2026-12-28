// Notecraft 批量截图（m07452 改造后：上下两格 + 可拖 bar + 多列文件夹列表）
//
// 用法: node cdp_batch3.mjs <调试端口> <输出目录>
//
// 与 cdp_batch2.mjs 的区别：这一版覆盖新增的 `?split=` / `?order=` 参数，
// 以及「右键菜单」「星级编辑窗」「标签编辑窗」三张需要真点出来的画面。
//
// 关于点击：Flutter web 把整个界面画在一张 canvas 上，DOM 里没有可点的元素，
// 但 canvas 本身是接收指针事件的 —— 所以用 CDP 的 Input.dispatchMouseEvent
// 直接按坐标派发鼠标事件是可行的。坐标从截图里量出来（先用不带点击的那批
// 图定位元素位置），下面 _CLICK 表里的数字就是这么来的。
import fs from 'node:fs';
import crypto from 'node:crypto';
import path from 'node:path';

const [port, outDir] = process.argv.slice(2);
const BASE = 'http://127.0.0.1:8131';

// [文件名, 宽, 高, query]
const SHOTS = [
  // ── 桌面 expanded ≥1100 ──────────────────────────────────────────
  ['desk-05-开始页.png', 1600, 1000, '?area=start'],
  ['desk-05-书架-网格.png', 1600, 1000, '?area=shelf'],
  ['desk-05-书架-列表.png', 1600, 1000, '?area=shelf&view=list'],
  ['desk-05-书架-文件夹列表多列.png', 1600, 1000, '?area=shelf&fview=list'],
  ['desk-05-书架-两格都列表.png', 1600, 1000, '?area=shelf&view=list&fview=list'],
  ['desk-05-书架-上下互换.png', 1600, 1000, '?area=shelf&order=books'],
  ['desk-05-书架-分栏偏下.png', 1600, 1000, '?area=shelf&split=0.62'],
  ['desk-05-书架-分栏偏上.png', 1600, 1000, '?area=shelf&split=0.24'],
  ['desk-05-书架-选中文件夹.png', 1600, 1000, '?area=shelf&folder=physics'],
  ['desk-05-书架-未归纳.png', 1600, 1000, '?area=shelf&folder=inbox'],
  // 置顶：图钉角标 + 无视排序排最前。置顶平时靠右键改，截图脚本点不出来，
  // 所以用 ?pin= 入参把界面直接摆到那个状态。
  [
    'desk-05-书架-置顶.png',
    1600,
    1000,
    '?area=shelf&pin=folder:physics,book:系统之美',
  ],
  ['desk-05-书架-深色.png', 1600, 1000, '?area=shelf&theme=dark'],
  ['desk-05-工作区.png', 1600, 1000, '?area=workspace'],
  ['desk-05-复习卡片.png', 1600, 1000, '?area=review'],
  ['desk-05-开始页-深色.png', 1600, 1000, '?area=start&theme=dark'],
  ['desk-05-书架-深色-列表.png', 1600, 1000, '?area=shelf&theme=dark&view=list'],
  // ── 平板 medium 720–1100 ─────────────────────────────────────────
  ['tab-05-开始页.png', 1024, 768, '?area=start'],
  ['tab-05-书架-网格.png', 1024, 768, '?area=shelf'],
  ['tab-05-书架-列表.png', 1024, 768, '?area=shelf&view=list'],
  ['tab-05-书架-文件夹列表多列.png', 1024, 768, '?area=shelf&fview=list'],
  ['tab-05-工作区.png', 1024, 768, '?area=workspace'],
  ['tab-05-复习卡片.png', 1024, 768, '?area=review'],
  // ── 手机 compact <720 ────────────────────────────────────────────
  ['phone-05-开始页.png', 390, 844, '?area=start'],
  ['phone-05-书架-网格.png', 390, 844, '?area=shelf'],
  ['phone-05-书架-列表.png', 390, 844, '?area=shelf&view=list'],
  ['phone-05-书架-文件夹列表多列.png', 390, 844, '?area=shelf&fview=list'],
  ['phone-05-书架-上下互换.png', 390, 844, '?area=shelf&order=books'],
  ['phone-05-工作区.png', 390, 844, '?area=workspace'],
  ['phone-05-复习卡片.png', 390, 844, '?area=review'],
];

// [文件名, 宽, 高, query, 点击序列]
// click = [x, y, button]；button 省略即左键。
//
// ★ 这张表现在是空的：右键菜单与两个编辑窗**改由 widget 测试验证**
// （`test/demo_smoke_test.dart` 的「书架：右键菜单与就地编辑」一组）。
//
// 为什么不用截图：Flutter web 把界面画在一张 canvas 上，要弹出菜单就得按坐标
// 派发鼠标事件，而坐标只能从截图里目测。实测同一列不同 y 的命中率都在飘
// （x=1087/1334 那一列，y=612 三个点全中、y=394 三个点全落空），
// 更麻烦的是菜单挂在 Overlay 上，等它渲染完再截图，收到的往往已经是关掉的画面。
// widget 测试是在组件树里真点 `find.text('置顶')`，既精确又能断言「改完认不认新值」，
// 这一层用截图永远验不了。
const CLICKED = [];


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
// release 版有 flutter_service_worker.js，会缓存 assets；禁掉，否则重编后截到的还是旧帧
await send('Network.enable');
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Network.setBypassServiceWorker', { bypass: true });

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

async function mouse(type, x, y, button = 'left') {
  await send('Input.dispatchMouseEvent', {
    type,
    x,
    y,
    button,
    buttons: type === 'mousePressed' ? (button === 'right' ? 2 : 1) : 0,
    clickCount: 1,
  });
}

async function tap(x, y, button = 'left') {
  await mouse('mouseMoved', x, y, 'none');
  await new Promise((r) => setTimeout(r, 80));
  await mouse('mousePressed', x, y, button);
  await new Promise((r) => setTimeout(r, 60));
  await mouse('mouseReleased', x, y, button);
}

async function capture(name, w, h, query, clicks) {
  const before = errors.length;
  await send('Emulation.setDeviceMetricsOverride', {
    width: w,
    height: h,
    deviceScaleFactor: 1,
    mobile: w < 720,
  });
  await send('Page.navigate', { url: BASE + query });
  const painted = await waitForPaint(20000);
  // 让 AnimatedSwitcher 的 260ms 淡入和图表绘制收尾
  await new Promise((x) => setTimeout(x, 900));

  for (const [x, y, btn] of clicks || []) {
    await tap(x, y, btn);
    await new Promise((r) => setTimeout(r, 700));
  }

  const shot = await send('Page.captureScreenshot', { format: 'png' });
  const file = path.join(outDir, name);
  let hash = 'NO-DATA';
  let kb = 0;
  if (shot.result?.data) {
    const buf = Buffer.from(shot.result.data, 'base64');
    fs.writeFileSync(file, buf);
    hash = crypto.createHash('md5').update(buf).digest('hex').slice(0, 10);
    kb = Math.round((buf.length * 0.75) / 1024);
  }
  const rep = {
    name,
    ok: !!shot.result?.data,
    painted,
    kb,
    hash,
    newErrors: errors.slice(before),
  };
  console.log(
    `${rep.ok ? 'OK ' : 'XX '} ${name}  ${w}x${h}  ${kb}KB  ${hash}` +
      `${painted ? '' : '  ⚠未确认首帧'}` +
      (errors.length - before ? `  ⚠${errors.length - before} 条控制台错误` : ''),
  );
  return rep;
}

fs.mkdirSync(outDir, { recursive: true });
const report = [];

for (const [name, w, h, query] of SHOTS) report.push(await capture(name, w, h, query));
for (const [name, w, h, query, clicks] of CLICKED) report.push(await capture(name, w, h, query, clicks));

// 同一批里两张一模一样的图 = 至少一张没真正重绘
const seen = new Map();
for (const r of report) {
  if (seen.has(r.hash)) console.log(`⚠ 重复帧: ${r.name} 与 ${seen.get(r.hash)} 完全相同`);
  else seen.set(r.hash, r.name);
}

const major = errors.filter((e) => !/favicon|manifest|Download the Flutter/.test(e));
console.log(`\n==== 汇总 ====`);
console.log(
  `成功 ${report.filter((r) => r.ok).length}/${report.length}，唯一帧 ${seen.size}/${report.length}`,
);
console.log(`控制台错误 ${major.length} 条`);
for (const e of major.slice(0, 12)) console.log('  ' + e);
ws.close();
process.exit(0);
