// Notecraft 批量截图 · v8（「详细信息」窗口，m08870）
//
// 用法: node cdp_batch4.mjs <调试端口> <输出目录>
//
// 与 cdp_batch3 的区别：这一版全部靠 `?detail=` / `?detailwin=` 网址入参把
// 详情窗直接摆出来，**不做任何坐标点击** —— 理由见 cdp_batch3 里那段说明：
// Flutter web 画在 canvas 上，菜单/窗口挂在 Overlay 上，按坐标点既不准、
// 又容易在渲染完成前就截到关掉的画面。
//
// `?detail=` 支持的写法：
//   folder:physics      看文件夹（左侧是内含书籍）
//   book:系统之美        看书（左侧是书页缩略图）
//   逗号分隔可以一次开多个，用来拍「多开 + 层叠 + 右下角最小化坞」
// `?detailwin=min` 让第一个窗口以最小化开局，拍还原按钮。
import fs from 'node:fs';
import crypto from 'node:crypto';
import path from 'node:path';

const [port, outDir, baseArg] = process.argv.slice(2);
// 默认 8131，但那个端口可能被别的构建（例如阅读器的 web-reader）占着 ——
// 传第三个参数就能指到自己的服务器上，免得截回来一堆别人的画面。
const BASE = baseArg ?? 'http://127.0.0.1:8131';

// [文件名, 宽, 高, query]
// ★ 入参里的名字跟着数据层走：文件夹 id 现在是 `phys` / `pol` / `key`
// （旧模型那套 all/inbox/physics/politics 已经不存在），书名是**笔记本名**。
const SHOTS = [
  // ── 桌面 expanded ≥1100 ──────────────────────────────────────────
  ['desk-08-详情-笔记本.png', 1600, 1000, '?area=shelf&detail=book:政治学导论'],
  [
    'desk-08-详情-笔记本-深色.png',
    1600,
    1000,
    '?area=shelf&theme=dark&detail=book:政治学导论',
  ],
  ['desk-08-详情-文件夹.png', 1600, 1000, '?area=shelf&detail=folder:phys'],
  [
    'desk-08-详情-文件夹-列表.png',
    1600,
    1000,
    '?area=shelf&fview=list&detail=folder:pol',
  ],
  // 系统文件夹：里面装的是「最近用过的笔记本」，导出它的样子好核对排序
  ['desk-08-详情-最近使用.png', 1600, 1000, '?area=shelf&detail=folder:recent'],
  // 多开：两个窗口层叠着摆，右下角没有坞（都在展开态）
  [
    'desk-08-详情-多开.png',
    1600,
    1000,
    '?area=shelf&detail=book:政治学导论,book:量子力学',
  ],
  // 最小化：一个展开 + 一个收进右下角
  [
    'desk-08-详情-最小化坞.png',
    1600,
    1000,
    '?area=shelf&detail=book:政治学导论,folder:phys&detailwin=min',
  ],
  // 从别的区开：详情窗压在开始页上（证明浮层盖住了顶栏/左栏/状态栏）
  ['desk-08-详情-压在开始页.png', 1600, 1000, '?detail=folder:pol'],
  // 右侧信息栏收起来：左预览铺满整窗，最右留一条 20px 窄轨点回来
  [
    'desk-08-详情-收起信息栏.png',
    1600,
    1000,
    '?area=shelf&detail=book:政治学导论&detailfields=closed',
  ],
  [
    'desk-08-详情-收起信息栏-文件夹.png',
    1600,
    1000,
    '?area=shelf&fview=list&detail=folder:pol&detailfields=closed',
  ],
  // ── 平板 medium 720–1100 ─────────────────────────────────────────
  ['tab-08-详情-笔记本.png', 1024, 768, '?area=shelf&detail=book:政治学导论'],
  ['tab-08-详情-文件夹.png', 1024, 768, '?area=shelf&detail=folder:phys'],
  ['tab-08-详情-深色.png', 1024, 768, '?area=shelf&theme=dark&detail=folder:pol'],
  // ── 手机 compact <720 ────────────────────────────────────────────
  ['phone-08-详情-笔记本.png', 390, 844, '?area=shelf&detail=book:政治学导论'],
  ['phone-08-详情-文件夹.png', 390, 844, '?area=shelf&detail=folder:phys'],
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

async function capture(name, w, h, query) {
  const before = errors.length;
  await send('Emulation.setDeviceMetricsOverride', {
    width: w,
    height: h,
    deviceScaleFactor: 1,
    mobile: w < 720,
  });
  await send('Page.navigate', { url: BASE + query });
  const painted = await waitForPaint(20000);
  // 详情窗里的缩略图要开文档 + 排版，比普通页面慢；多等一会儿。
  // 另外 AnimatedSwitcher 的 260ms 淡入也要收尾。
  // 等页面画完。默认 2600ms：详情窗要开文档 + 排版，比普通页面慢。
  // verify.ps1 的 -WaitMs 走这个环境变量覆盖它 —— 调小能省时间，但调太小会
  // 截到没画完的帧，表现是同一批里出现完全相同的两张，脚本自己会报出来。
  const waitMs = Number(process.env.SHOT_WAIT_MS || 2600);
  await new Promise((x) => setTimeout(x, waitMs));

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

// 平板与手机已暂停开发（m10886「完全暂停平板和手机的开发，加速开发进程」），
// 默认只跑桌面那几张。要连它们一起拍就再加第四个参数 `all`。
const wantAll = process.argv[4] === 'all';
const list = wantAll ? SHOTS : SHOTS.filter(([n]) => n.startsWith('desk-'));
if (!wantAll) console.log(`（桌面批：${list.length} 张，跳过 ${SHOTS.length - list.length} 张平板/手机）`);

for (const [name, w, h, query] of list) report.push(await capture(name, w, h, query));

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
// 给脚本读的一行，纯 ASCII：verify.ps1 用正则抓它。中文那几行是给人看的，
// 而 PowerShell 抓子进程输出时按控制台代码页解码，中文有时会变成乱码，
// 正则就匹配不上了 —— 所以汇总结果必须另外留一份 ASCII 的。
console.log(
  `SUMMARY ok=${report.filter((r) => r.ok).length}/${report.length}` +
    ` unique=${seen.size}/${report.length} errors=${major.length}`,
);
for (const e of major.slice(0, 12)) console.log('  ' + e);
ws.close();
process.exit(0);
