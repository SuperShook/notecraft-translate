// 通用 CDP 探针：打开一个 URL，收控制台消息与未捕获异常，等一会儿，再求值一个表达式。
//
//   node cdp_eval.mjs <调试端口> <url> <表达式> [等待毫秒] [宽] [高]
//
// 用途：验证 reader.html 这类「模块脚本 + 异步加载」的页面到底走到哪一步了 ——
// 截图只能看到画出来的东西，看不到抛出来的异常。
const [port, url, expr, waitArg, wArg, hArg] = process.argv.slice(2);
if (!port || !url || !expr) {
  console.error('用法: node cdp_eval.mjs <端口> <url> <表达式> [等待毫秒] [宽] [高]');
  process.exit(1);
}
const WAIT = Number(waitArg || 6000);
const W = Number(wArg || 1200);
const H = Number(hArg || 900);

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
  if (m.method === 'Log.entryAdded') {
    logs.push(`[log:${m.params.entry.level}] ${m.params.entry.text}`);
  }
});
await new Promise((r) => ws.addEventListener('open', r));

await send('Runtime.enable');
await send('Log.enable');
await send('Page.enable');
await send('Network.enable');
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 1, mobile: false });
// Edge 的「自动深色」会把浅色背景算成暗色，截图会误导判断 —— 关掉它再看真实颜色
try { await send('Emulation.setAutoDarkModeOverride', { enabled: false }); } catch {}
await send('Page.navigate', { url });
await new Promise((r) => setTimeout(r, WAIT));

let value;
try {
  const r = await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true });
  value = r.exceptionDetails ? { error: r.exceptionDetails.text } : r.result.value;
} catch (e) {
  value = { error: String(e.message) };
}

console.log('=== 控制台 ===');
console.log(logs.length ? logs.join('\n') : '(无)');
console.log('=== 求值 ===');
console.log(JSON.stringify(value, null, 2));
try { await fetch(`http://127.0.0.1:${port}/json/close/${tab.id}`); } catch {}
process.exit(0);
