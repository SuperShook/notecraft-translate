// 临时排查：连续导航到底哪一步没生效
const [port] = process.argv.slice(2);

async function list() {
  const res = await fetch(`http://127.0.0.1:${port}/json/list`);
  return res.json();
}

const targets = await list();
console.log(`--- ${targets.length} 个 target ---`);
for (const t of targets) {
  console.log(`${t.type}\t${t.url.slice(0, 90)}`);
}
