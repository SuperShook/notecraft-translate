import re
path = r'H:/DSH workspace/notecraft-reader/win-ab2.log'
lines = open(path, encoding='utf-8', errors='replace').read().splitlines()
sess = []
cur = None
for ln in lines:
    if '===== 启动' in ln:
        cur = {'ovl': None, 'frames': 0, 'bare': 0, 'ge': 0, 'gs': 0, 'lines': 0, 'err': 0}
        sess.append(cur)
        continue
    if cur is None: continue
    cur['lines'] += 1
    m = re.search(r'ovl=(\S+)', ln)
    if m and cur['ovl'] is None: cur['ovl'] = m.group(1)
    if 'FRAMES n=' in ln: cur['frames'] += 1
    if 'INT-END' in ln: cur['ge'] += 1
    if 'INT-START' in ln: cur['gs'] += 1
    if '[ERROR' in ln or 'Exception' in ln: cur['err'] += 1
for i, s in enumerate(sess):
    print('sess%d ovl=%-5s lines=%-5d INT-START=%d INT-END=%d FRAMES=%d errors=%d' % (
        i, str(s['ovl']), s['lines'], s['gs'], s['ge'], s['frames'], s['err']))
print()
print('--- 含 FRAMES 的行样例 ---')
for ln in lines:
    if 'FRAMES' in ln:
        print(ln[-160:])
        break
print('--- 含 INT-BUILDS 的行样例 ---')
for ln in lines:
    if 'INT-BUILDS' in ln:
        print(ln[-140:])
        break
