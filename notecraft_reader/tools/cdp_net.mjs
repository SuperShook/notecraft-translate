// 找出页面里的 404 与启动失败原因。
//   node cdp_net.mjs <端口> <url>
const [port, url] = process.argv.slice(2);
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
const bad = [];
const errs = [];
ws.addEventListener('message', (e) => {
  const m = JSON.parse(e.data);
  if (m.id && waiting.has(m.id)) {
    const { resolve, reject } = waiting.get(m.id);
    waiting.delete(m.id);
    m.error ? reject(new Error(JSON.stringify(m.error))) : resolve(m.result);
    return;
  }
  if (m.method === 'Network.responseReceived' && m.params.response.status >= 400) {
    bad.push(`${m.params.response.status} ${m.params.response.url}`);
  }
  if (m.method === 'Network.loadingFailed') {
    bad.push(`FAIL ${m.params.errorText} ${m.params.requestId}`);
  }
  if (m.method === 'Runtime.exceptionThrown') {
    errs.push(m.params.exceptionDetails.text + ' :: ' + (m.params.exceptionDetails.exception?.description ?? '').slice(0, 400));
  }
  if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error') {
    errs.push('LOG ' + m.params.entry.text.slice(0, 300));
  }
});
await new Promise((r) => ws.addEventListener('open', r));
await send('Page.enable');
await send('Network.enable');
await send('Runtime.enable');
await send('Log.enable');
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Emulation.setDeviceMetricsOverride', { width: 1400, height: 950, deviceScaleFactor: 1, mobile: false });
await send('Page.navigate', { url });
await new Promise((r) => setTimeout(r, 25000));
const state = await send('Runtime.evaluate', {
  expression: `(() => {
    const g = document.querySelector('flt-glass-pane');
    return { glassChildren: g ? g.childElementCount : -1, sem: document.querySelectorAll('flt-semantics').length };
  })()`,
  returnByValue: true,
});
console.log('=== 4xx/失败请求 ===');
console.log(bad.length ? [...new Set(bad)].join('\n') : '(无)');
console.log('=== 异常/错误 ===');
console.log(errs.length ? [...new Set(errs)].join('\n') : '(无)');
console.log('=== 状态 ===', JSON.stringify(state.result?.value));
ws.close();
process.exit(0);
