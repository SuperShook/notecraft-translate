#!/usr/bin/env bash
# ai/backup.sh — 未提交改动的快照（本仓库 2026-11-20 后无提交，工作区就是唯一真值）
#
# 用法：bash ai/backup.sh [输出根目录]
# 产出：<根>/<时间戳>/{wip.tar.gz, FILES.txt, SHA256SUMS}
# 规矩：动任何未提交文件之前先跑它；跑完把路径记进 ai/LEDGER.md。
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-H:/DSH workspace/_backups/notecraft-reader}"; STAMP="$(date +%Y%m%d-%H%M%S)"; DEST="$OUT/$STAMP"
mkdir -p "$DEST"
git status --porcelain=v1 -z --untracked-files=all | tr '\0' '\n' | cut -c4- \
  | grep -vE '^(app/build/|app/\.tmp-testlogs/|\.dart_tool/|app/\.dart_tool/)' > "$DEST/FILES.txt" || true
tar -czf "$DEST/wip.tar.gz" -T "$DEST/FILES.txt" 2>/dev/null || true
node -e "const fs=require('fs'),c=require('crypto');const L=fs.readFileSync(process.argv[1],'utf8').split(/\r?\n/).filter(Boolean);const O=[];for(const p of L){try{O.push(c.createHash('sha256').update(fs.readFileSync(p)).digest('hex')+'  '+p)}catch(e){}}fs.writeFileSync(process.argv[2],O.join('\n'))" "$DEST/FILES.txt" "$DEST/SHA256SUMS" || true
printf 'snapshot: %s\nfiles: %s\nbytes: %s\n' "$DEST" "$(wc -l < "$DEST/FILES.txt")" "$(wc -c < "$DEST/wip.tar.gz")"
