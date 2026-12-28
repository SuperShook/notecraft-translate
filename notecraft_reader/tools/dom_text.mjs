// 把设计稿某一屏的可见文字取回来 —— 校数字用它，不用读图。
//
//   node dom_text.mjs <调试端口> <URL> [关键字…]
//
// 为什么要有这个：效果图里最容易错的就是「说 4 个、其实只有 3 个」这类
// 数字对不上。读 1568×980 的图去数胶囊，又慢又容易看错；而 innerText
// 一个字都不会漏。改完稿先跑这个核对数字，确认无误再去拍图。
//
// 给了关键字就只打印包含关键字的行，免得整屏文字灌进来。
import fs from 'node:fs';

const [port, url, ...keys] = process.argv.slice(2);
if (!port || !url) {
  console.error('用法: node dom_text.mjs <端口> <URL> [关键字…]');
  process.exit(1);
}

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
// 静态稿也要禁缓存：改一个字符回来看见的还是上一版的话，这个工具就等于没有。
await send('Network.enable');
await send('Network.setCacheDisabled', { cacheDisabled: true });
await send('Network.setBypassServiceWorker', { bypass: true });

await send('Page.navigate', { url });
await new Promise((r) => setTimeout(r, 500));

const { result } = await send('Runtime.evaluate', {
  expression: 'document.body.innerText',
  returnByValue: true,
});

const lines = String(result.value).split('\n').map((s) => s.trim()).filter(Boolean);
const hit = keys.length
  ? lines.filter((l) => keys.some((k) => l.includes(k)))
  : lines;
console.log(hit.join('\n'));
ws.close();
process.exit(0);
