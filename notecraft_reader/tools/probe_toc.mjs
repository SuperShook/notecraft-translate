// 目录跳转落点探针：逐条点目录，量「目标标题到底落在页面的哪个位置」。
//
//   node probe_toc.mjs <调试端口> <reader.html 的 URL> [条数]
//
// 用户的抱怨是「怎么跳转在页面上中下的都有」。要判断这是 foliate 的固有行为
// （分页模式下标题落在它排版所在的列，竖向位置由文字流决定），还是我们算错了页，
// 唯一办法是把每个目标的真实矩形量出来。
const [port, url, nArg] = process.argv.slice(2);
if (!port || !url) {
  console.error('用法: node probe_toc.mjs <端口> <url> [条数]');
  process.exit(1);
}
const N = Number(nArg || 8);

const res = await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' });
const tab = await res.json();
const ws = new WebSocket(tab.webSocketDebuggerUrl);

let seq = 0;
const waiting = new Map();
const logs = [];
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
    return;
  }
  if (m.method === 'Runtime.exceptionThrown') {
    logs.push('[exception] ' + (m.params.exceptionDetails.exception?.description ?? ''));
  }
});
await new Promise((r) => ws.addEventListener('open', r));
await send('Runtime.enable');
await send('Page.enable');
await send('Network.enable');
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Emulation.setDeviceMetricsOverride', { width: 1500, height: 950, deviceScaleFactor: 1, mobile: false });
try { await send('Emulation.setAutoDarkModeOverride', { enabled: false }); } catch {}
await send('Page.navigate', { url });

const EXPR = `
(async () => {
  const sleep = (ms) => new Promise(r => setTimeout(r, ms));
  for (let i = 0; i < 120 && !window.__reader; i++) await sleep(250);
  const R = window.__reader;
  for (let i = 0; i < 120; i++) { await sleep(500); if (R.view(0)?.book) break }
  await sleep(2500);

  const toc = R.toc().filter(t => t.href);
  const out = [];
  for (const t of toc.slice(0, ${N})) {
    try { await R.view(0).goTo(t.href) } catch (e) { out.push({ label: t.label, href: t.href, error: String(e.message) }); continue }
    await sleep(1200);
    const r = R.view(0).renderer;
    const sr = r?.shadowRoot;
    const cont = sr?.querySelector('#container')?.getBoundingClientRect?.();
    const frame = sr?.querySelector('iframe');
    const vrect = r?.getBoundingClientRect?.();
    const frag = (t.href.split('#')[1] || '');
    let hit = null;
    for (const { doc } of r?.getContents?.() ?? []) {
      if (!doc) continue;
      let el = null;
      try { el = frag ? doc.getElementById(decodeURIComponent(frag)) : null } catch {}
      if (!el) {
        // 没有 id 就按标题文字找
        const all = [...doc.querySelectorAll('h1,h2,h3,h4,p')];
        el = all.find(e => (e.textContent || '').trim().startsWith((t.label || '').trim().slice(0, 12)));
      }
      if (!el) continue;
      const b = el.getBoundingClientRect();
      const fb = frame.getBoundingClientRect();
      hit = { top: Math.round(b.top + fb.top - (cont?.top ?? 0)), left: Math.round(b.left + fb.left - (cont?.left ?? 0)) };
      break;
    }
    const loc = R.view(0)?.lastLocation ?? {};
    out.push({
      label: (t.label || '').slice(0, 24),
      href: (t.href || '').slice(-24),
      page: loc.page, pages: loc.pages,
      containerH: cont ? Math.round(cont.height) : null,
      containerW: cont ? Math.round(cont.width) : null,
      hit,
      posInPage: hit && cont ? Math.round((hit.top / cont.height) * 100) + '%' : null,
    });
  }
  return { count: toc.length, rows: out };
})()
`;

let value;
try {
  const r = await send('Runtime.evaluate', { expression: EXPR, awaitPromise: true, returnByValue: true });
  value = r.exceptionDetails ? { error: r.exceptionDetails.text, detail: r.exceptionDetails.exception?.description } : r.result.value;
} catch (e) {
  value = { error: String(e.message) };
}
if (logs.length) console.log('=== 异常 ===\n' + logs.slice(-8).join('\n'));
console.log(JSON.stringify(value, null, 1));
try { await fetch(`http://127.0.0.1:${port}/json/close/${tab.id}`); } catch {}
process.exit(0);
