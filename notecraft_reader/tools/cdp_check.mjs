// 临时排查脚本：确认 Page.navigate 到底有没有换文档
import fs from 'node:fs';

const [port, url] = process.argv.slice(2);

async function findPage() {
  for (let i = 0; i < 60; i++) {
    try {
      const res = await fetch(`http://127.0.0.1:${port}/json/list`);
      const list = await res.json();
      const page = list.find((t) => t.type === 'page');
      if (page && page.webSocketDebuggerUrl) return page;
    } catch {
      // 继续等
    }
    await new Promise((r) => setTimeout(r, 500));
  }
  throw new Error('CDP 连不上');
}

const page = await findPage();
const ws = new WebSocket(page.webSocketDebuggerUrl);
let seq = 0;
const pending = new Map();

ws.addEventListener('message', (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) {
    pending.get(msg.id)(msg);
    pending.delete(msg.id);
  }
});

function send(method, params = {}) {
  return new Promise((resolve) => {
    const id = ++seq;
    pending.set(id, resolve);
    ws.send(JSON.stringify({ id, method, params }));
  });
}

await new Promise((r) => ws.addEventListener('open', r, { once: true }));
await send('Page.enable');

const nav = await send('Page.navigate', { url });
console.log('navigate result:', JSON.stringify(nav).slice(0, 400));
await new Promise((r) => setTimeout(r, 8000));

const loc = await send('Runtime.evaluate', {
  expression: 'JSON.stringify({href: location.href, search: location.search, title: document.title, canvases: document.querySelectorAll("canvas").length, flutterOk: !!document.querySelector("flutter-view")})',
  returnByValue: true,
});
console.log('location:', JSON.stringify(loc.result?.result?.value));
ws.close();
process.exit(0);
