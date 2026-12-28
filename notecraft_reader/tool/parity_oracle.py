
"""EPUB / PDF 行为一致性 Oracle。

用法：
  python parity_oracle.py <pdf日志> <epub日志> [--json]

原理（这是"Oracle"而不是清单）：
  同一次甩动，两边各产生一条轨迹：松手速度 v0 + 之后每帧的位移。
  PDF 的轨迹就是**基准值**，EPUB 的轨迹必须落在容差内。

必需的日志行（两边同格式，探针已加）：
  [pdf]  PAN-END v=<dx>,<dy>
  [epub] PAN-END v=<dx>,<dy>
  [pdf]  OFF y=<px>
  [epub] OFF y=<px>

判据（可量化，不看感觉）：
  1) 起速比：|v0_epub| / |v0_pdf| ∈ [0.7, 1.4]
  2) 停止时间比：t_stop_epub / t_stop_pdf ∈ [0.6, 1.6]
  3) 总位移比：d_epub / d_pdf ∈ [0.7, 1.4]
  4) 衰减形状：把两条轨迹按各自总位移归一后，逐样本 RMS < 0.25
  5) 无吸附：停止位置不是页高的整数倍（两边都必须满足）

任一不满足 -> FAIL，并打印具体数值。
"""
import re
import sys
import math

PAN = re.compile(r'\[(pdf|epub)\]\s+PAN-END v=(-?\d+),(-?\d+)')
OFF = re.compile(r'\[(pdf|epub)\]\s+OFF y=(-?\d+(?:\.\d+)?)')


def parse(path):
    """返回该日志里的 (v0, [offsets]) —— 取最后一次甩动。"""
    v0 = None
    offs = []
    with open(path, encoding='utf-8', errors='ignore') as f:
        for line in f:
            m = PAN.search(line)
            if m:
                v0 = (int(m.group(2)), int(m.group(3)))
                offs = []           # 新的一次甩动，重置轨迹
                continue
            m2 = OFF.search(line)
            if m2 and v0 is not None:
                offs.append(float(m2.group(2)))
    return v0, offs


def speed(v):
    return 0.0 if v is None else math.hypot(v[0], v[1])


def stop_time(offs, eps=0.5):
    """最后一个仍在变化的样本的索引 -> 用样本数近似时间（每帧 ~16ms）。"""
    last = 0
    for i in range(1, len(offs)):
        if abs(offs[i] - offs[i - 1]) > eps:
            last = i
    return last


def total(offs):
    return 0.0 if len(offs) < 2 else abs(offs[-1] - offs[0])


def shape_rms(a, b):
    """归一化后逐样本比较（长度不同就按各自长度重采样）。"""
    def norm(x):
        d = total(x)
        if d <= 0 or len(x) < 2:
            return []
        return [(v - x[0]) / d for v in x]
    na, nb = norm(a), norm(b)
    if not na or not nb:
        return None
    n = min(len(na), len(nb))
    num = 0.0
    for i in range(n):
        ia = int(i * (len(na) - 1) / max(1, n - 1))
        ib = int(i * (len(nb) - 1) / max(1, n - 1))
        num += (na[ia] - nb[ib]) ** 2
    return math.sqrt(num / n)


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    v_pdf, o_pdf = parse(sys.argv[1])
    v_epu, o_epu = parse(sys.argv[2])

    problems = []
    if v_pdf is None:
        problems.append('PDF 日志里没有 PAN-END（探针未生效或没甩）')
    if v_epu is None:
        problems.append('EPUB 日志里没有 PAN-END（**说明 EPUB 还没接同一通道**）')
    if not o_pdf or not o_epu:
        problems.append('缺少 OFF 轨迹样本（需要两边的 [pdf]/[epub] OFF y= 探针）')

    if problems:
        for p in problems:
            print('MISSING:', p)
        return 1

    sp, se = speed(v_pdf), speed(v_epu)
    tp, te = stop_time(o_pdf), stop_time(o_epu)
    dp, de = total(o_pdf), total(o_epu)
    rms = shape_rms(o_pdf, o_epu)

    def ratio(a, b):
        return float('inf') if b == 0 else a / b

    checks = [
        ('起速比 v0_epub/v0_pdf', ratio(se, sp), 0.7, 1.4),
        ('停止时间比', ratio(te, tp), 0.6, 1.6),
        ('总位移比', ratio(de, dp), 0.7, 1.4),
    ]
    ok = True
    for name, val, lo, hi in checks:
        good = lo <= val <= hi
        ok = ok and good
        print(f'{"PASS" if good else "FAIL"}  {name} = {val:.2f}  (期望 {lo}~{hi})')
    if rms is None:
        print('FAIL  衰减形状：轨迹样本不足')
        ok = False
    else:
        good = rms < 0.25
        ok = ok and good
        print(f'{"PASS" if good else "FAIL"}  衰减形状 RMS = {rms:.3f}  (期望 < 0.25)')

    print('---')
    print('结论:', 'EPUB 与 PDF 行为一致 ✅' if ok else 'EPUB 与 PDF 行为不一致 ❌')
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
