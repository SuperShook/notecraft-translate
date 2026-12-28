import re, statistics
path = r'H:/DSH workspace/notecraft-reader/win-cost.log'
lines = open(path, encoding='utf-8', errors='replace').read().splitlines()
sess = []
cur = None
for ln in lines:
    if '===== 启动' in ln:
        cur = {'ovl': None, 'p50': [], 'max': [], 'n': []}
        sess.append(cur)
        continue
    if cur is None: continue
    m = re.search(r'ovl=(\S+)', ln)
    if m and cur['ovl'] is None: cur['ovl'] = m.group(1)
    m = re.search(r'FRAME-COST n=(\d+) p50=([\d.]+)ms max=([\d.]+)ms', ln)
    if m:
        cur['n'].append(int(m.group(1)))
        cur['p50'].append(float(m.group(2)))
        cur['max'].append(float(m.group(3)))
for i, s in enumerate(sess):
    if not s['p50']:
        print('sess%d ovl=%-6s 无数据' % (i, str(s['ovl'])))
        continue
    print('sess%d ovl=%-6s 手势=%d 每帧p50均值=%.1fms 最长帧=%.1fms 总帧数=%d' % (
        i, str(s['ovl']), len(s['p50']), sum(s['p50'])/len(s['p50']), max(s['max']), sum(s['n'])))
