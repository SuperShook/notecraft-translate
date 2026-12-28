import re, statistics
path = r'H:/DSH workspace/notecraft-reader/win-ab2.log'
lines = open(path, encoding='utf-8', errors='replace').read().splitlines()
sessions = []
cur = None
for ln in lines:
    if '===== 启动' in ln:
        cur = {'ovl': None, 'gaps': [], 'moves': [], 'bmax': [], 'rmax': [], 'v0': 0, 'g': 0}
        sessions.append(cur)
        continue
    if cur is None:
        continue
    m = re.search(r'ovl=(\S+)', ln)
    if m and cur['ovl'] is None:
        cur['ovl'] = m.group(1)
    if 'INT-GAPS' in ln:
        mm = re.search(r'INT-GAPS \[([^\]]*)\]', ln)
        if mm:
            for t in mm.group(1).split(','):
                t = t.strip()
                if t:
                    cur['gaps'].append(int(t))
    if 'INT-END' in ln:
        cur['g'] += 1
    if 'FRAMES n=' in ln:
        for mm in re.finditer(r'b=([\d.]+)/r=([\d.]+)', ln):
            cur['bmax'].append(float(mm.group(1)))
            cur['rmax'].append(float(mm.group(2)))
print('%-8s %-6s %-8s %-8s %-8s %-8s' % ('ovl', 'gestures', 'gapP50', 'gapP90', 'bMaxList', 'rMaxList'))
for s in sessions:
    if not s['gaps'] and not s['bmax']:
        print('%-8s 空' % str(s['ovl']))
        continue
    gp = sorted(s['gaps'])
    p50 = gp[len(gp)//2] if gp else -1
    p90 = gp[int(len(gp)*0.9)] if gp else -1
    print('%-8s %-6d %-8s %-8s %-8s %-8s' % (
        str(s['ovl']), s['g'],
        p50, p90,
        [round(x,1) for x in sorted(s['bmax'], reverse=True)[:3]],
        [round(x,1) for x in sorted(s['rmax'], reverse=True)[:3]]))
