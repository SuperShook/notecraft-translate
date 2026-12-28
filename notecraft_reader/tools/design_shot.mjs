// 设计稿批量截图：一个 CDP 会话里把 screens11.html 的 7 张 ?s= 全拍完。
//
//   node design_shot.mjs <调试端口> <输出目录> <页面URL> [宽] [高]
//
// 之前每张都单起一次标签页、每张都等「连续三帧相同」——设计稿是纯静态 HTML，
// 没有异步排版，那套判据白等。改成同一个标签页里顺序导航 + 等一帧，7 张几秒完事。
//
// 顺带做一次「有没有拍重」的自检：两张图逐字节完全相同基本只有两种可能 ——
// 页面根本没换（?s= 没生效），或者导航被缓存挡住。这种情况一定要报出来，
// 否则会拿着一张旧图以为改动生效了。
import fs from 'node:fs';
import path from 'node:path';

const [port, outDir, page, wArg, hArg] = process.argv.slice(2);
if (!port || !outDir || !page) {
  console.error('用法: node design_shot.mjs <端口> <输出目录> <页面URL> [宽] [高]');
  process.exit(1);
}
const W = Number(wArg || 1568);
const H = Number(hArg || 980);

const SCREENS = [
  ['01-书架.png', 'shelf'],
  // 02 本身就是「右上角控件在干活」那一态（SORT 默认就是 chip），
  // 所以不再另拍一张同状态的 08 —— 拍了也是逐字节相同。
  ['02-书架-列表视图.png', 'shelfList'],
  ['03-书籍库.png', 'library'],
  ['04-书籍库-选书模式.png', 'libraryPick'],
  ['05-笔记本详情.png', 'notebookDetail'],
  ['06-书详情.png', 'bookDetail'],
  ['07-标签搜索.png', 'tagSearch'],
  // 标签的增删改查没法靠一只鼠标点出来（弹层 + 悬停才露的叉），
  // 所以把中间态也做成入参直接摆出来：搜索命中、悬停态删整标签、
  // 确认条、某个笔记本上就地加标签。第 7 张是入口，这三张是那三件事。
  ['08-标签-搜索命中.png', 'shelf&tagwin=1&tag=政治&tq=治'],
  ['09-标签-删整标签确认.png', 'shelf&tagwin=1&tag=重点&tagdel=重点'],
  ['10-标签-就地加标签.png', 'shelf&tagwin=1&tag=需复习&tagadd=政治学导论'],
  ['11-标签-操作回执.png', 'shelf&tagwin=1&tag=重点&toast=已给「政治学导论」加上标签「方法论」'],
  // 两套排序是联动的，得把另外两态也拍下来才看得出「谁灰谁亮」：
  // 点过列头之后控件变灰、列头亮起；同一列再点一次翻正反。
  ['12-列表-列排序升序.png', 'shelfList&sort=col&col=rating&dir=asc'],
  ['13-列表-列排序降序.png', 'shelfList&sort=col&col=rating&dir=desc'],
  // 标签本身的三件事（改名 / 换色 / 删掉）在右键菜单里。菜单是浮层、
  // 还得先发生一次右键，同样没法靠坐标点出来，所以也做成入参。
  ['14-标签-右键菜单.png', 'shelf&tagwin=1&cmenu=重点'],
  ['15-标签-右键改名.png', 'shelf&tagwin=1&cmenu=重点&cedit=rename'],
  ['16-标签-右键换色.png', 'shelf&tagwin=1&cmenu=重点&cedit=color'],
  // 单击选中 / 双击打开这一套是「整行都能点、但只有双击会跳走」，静态图上
  // 看不出区别 —— 只有把选中态摆出来才看得见（封面描边 + 勾 + 顶上的操作条）。
  ['17-书架-选中三个.png', 'shelf&sel=政治学导论,制度与治理,量子力学'],
  ['18-列表-选中三个.png', 'shelfList&sel=政治学导论,制度与治理,量子力学'],
  // 光标上拿着标签那一态。它证明「批量贴标签只有一处落点」：从标签窗的
  // 「贴到…」转发过来，书架列表顶部换成贴标签条，点一行贴一个。
  ['19-列表-贴标签态.png', 'shelfList&paste=重点'],
  ['20-标签-选好标签待贴.png', 'shelfList&sel=政治学导论,制度与治理&seltag=1'],
  // 文件夹那一格也有自己的视图切换（与笔记本那格各管各的）。文件夹一共就
  // 六七个、信息量少，列表视图的价值是「一屏全看见 + 能按上次打开排」，
  // 所以单独拍一张证明这个开关真的接上了、不是只有笔记本那一个能用。
  ['21-书架-文件夹列表视图.png', 'shelf&fview=list'],
  ['22-全列表-文件夹列表视图.png', 'shelfList&fview=list'],
];

fs.mkdirSync(outDir, { recursive: true });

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

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

let ok = 0;
const seen = new Map();
for (const [name, key] of SCREENS) {
  const url = page + (page.includes('?') ? '&' : '?') + 's=' + key;
  await send('Page.navigate', { url });
  await sleep(420);
  const { data } = await send('Page.captureScreenshot', { format: 'png' });
  fs.writeFileSync(path.join(outDir, name), Buffer.from(data, 'base64'));
  const dup = seen.get(data);
  if (dup) console.log(`WARN ${name} 与 ${dup} 逐字节相同`);
  else seen.set(data, name);
  ok++;
}

console.log(`SUMMARY ok=${ok}/${SCREENS.length} unique=${seen.size}/${SCREENS.length} -> ${outDir}`);
ws.close();
process.exit(0);
