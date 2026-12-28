// 阅读器几何探针：把五种视图逐个套上去，量出「容器 / 列 / 页」的真实尺寸。
//
//   node probe_geom.mjs <调试端口> <reader.html 的 URL> [窗口宽] [窗口高]
//
// 为什么要量而不是看图：foliate 的页宽是算出来的
//   divisor = min(maxColumnCount, ceil(containerSize / maxInlineSize))
//   columnWidth = containerSize / divisor - gap
// 我们只是把 max-inline-size / max-column-count 两个属性递进去，中间还有
// #container 的网格宽度、gap 的百分比换算两道弯 —— 只看截图猜不出来。
const [port, url, wArg, hArg] = process.argv.slice(2);
if (!port || !url) {
  console.error('用法: node probe_geom.mjs <端口> <url> [宽] [高]');
  process.exit(1);
}
const W = Number(wArg || 1500);
const H = Number(hArg || 950);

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
  if (m.method === 'Runtime.consoleAPICalled') {
    logs.push(`[${m.params.type}] ` + m.params.args.map((a) => a.value ?? a.description ?? a.type).join(' '));
  }
  if (m.method === 'Runtime.exceptionThrown') {
    const d = m.params.exceptionDetails;
    logs.push('[exception] ' + (d.exception?.description ?? d.text));
  }
});
await new Promise((r) => ws.addEventListener('open', r));

await send('Runtime.enable');
await send('Page.enable');
await send('Network.enable');
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 1, mobile: false });
try { await send('Emulation.setAutoDarkModeOverride', { enabled: false }); } catch {}
await send('Page.navigate', { url });

const EXPR = `
(async () => {
  const sleep = (ms) => new Promise(r => setTimeout(r, ms));
  for (let i = 0; i < 120 && !window.__reader; i++) await sleep(250);
  if (!window.__reader) return { error: 'no __reader' };
  const R = window.__reader;

  const probe = () => {
    const paneEls = [...document.querySelectorAll('#panes > .pane')];
    return {
      panes: paneEls.length,
      paneW: paneEls.map(p => p.clientWidth),
      each: paneEls.map((pane) => {
        const view = pane.querySelector('foliate-view');
        if (!view) return null;
        const r = view.renderer;
        const sr = r?.shadowRoot;
        const top = sr?.querySelector('#top');
        const cont = sr?.querySelector('#container');
        const frame = sr?.querySelector('iframe');
        const doc = frame?.contentDocument;
        const cs = top ? getComputedStyle(top) : null;
        const body = doc?.body;
        const br = body?.getBoundingClientRect();
        return {
          viewW: Math.round(view.getBoundingClientRect().width),
          rendererW: r ? Math.round(r.getBoundingClientRect().width) : null,
          containerW: cont ? Math.round(cont.getBoundingClientRect().width) : null,
          iframeW: frame ? Math.round(frame.getBoundingClientRect().width) : null,
          bodyW: br ? Math.round(br.width) : null,
          bodyX: br ? Math.round(br.x) : null,
          maxInline: cs?.getPropertyValue('--_max-inline-size').trim(),
          maxCols: cs?.getPropertyValue('--_max-column-count-spread').trim(),
          maxWidth: cs?.getPropertyValue('--_max-width').trim(),
          gap: cs?.getPropertyValue('--_gap').trim(),
          attr: {
            flow: r?.getAttribute('flow'),
            inline: r?.getAttribute('max-inline-size'),
            cols: r?.getAttribute('max-column-count'),
            block: r?.getAttribute('max-block-size'),
          },
          pages: r?.pages ?? null,
          page: r?.page ?? null,
        };
      }),
    };
  };

  const out = {};
  const setMode = async (label, style_, panes) => {
    await R.mode(style_);
    await R.setPanes(panes);
    await sleep(1400);
    out[label] = probe();
  };

  window.__reader.open('books/real-fogg.epub', 'real-fogg.epub');
  for (let i = 0; i < 120; i++) {
    await sleep(500);
    if (R.view(0)?.book) break;
  }
  await sleep(2500);

  await setMode('single',       { flow: 'paginated', columns: 1, margin: 26, gap: 14 }, 1);
  await setMode('singleScroll', { flow: 'scrolled',  columns: 1, margin: 26, gap: 14 }, 1);
  await setMode('spread',       { flow: 'paginated', columns: 2, margin: 26, gap: 14 }, 1);
  await setMode('spreadScroll', { flow: 'scrolled',  columns: 2, margin: 26, gap: 14 }, 1);
  await setMode('split',        { flow: 'paginated', columns: 1, margin: 26, gap: 14 }, 2);

  out.viewport = { w: innerWidth, h: innerHeight };
  return out;
})()
`;

let value;
try {
  const r = await send('Runtime.evaluate', { expression: EXPR, awaitPromise: true, returnByValue: true });
  value = r.exceptionDetails ? { error: r.exceptionDetails.text, detail: r.exceptionDetails.exception?.description } : r.result.value;
} catch (e) {
  value = { error: String(e.message) };
}

if (logs.length) {
  console.log('=== 控制台 ===');
  console.log(logs.slice(-25).join('\n'));
}
console.log('=== 几何 ===');
console.log(JSON.stringify(value, null, 2));
try { await fetch(`http://127.0.0.1:${port}/json/close/${tab.id}`); } catch {}
process.exit(0);
