#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""手写样本判卷：把产品产出的文字层 PDF 与 truth.json 对比。

用法：
    python fixtures/handwriting/score.py out_textlayer.pdf [--tier real]

输出：逐例的编辑距、字符正确率、整行是否完全一致，以及汇总。

⚠️ 这些是**合成**样本，用于回归（可复现、真值已知）。
   不代表真人手写识别率 —— 真人连笔/草书会更低。
"""
from __future__ import annotations
import argparse
import json
import os
import re
import sys

try:
    import pymupdf
except ImportError:
    raise SystemExit("需要 pymupdf: pip install pymupdf")

HERE = os.path.dirname(os.path.abspath(__file__))


def norm(s: str) -> str:
    """去空白（含全角），比对时不因空格判定失败。"""
    return re.sub(r"[\s\u3000]", "", s)


def lev(a: str, b: str) -> int:
    if a == b:
        return 0
    prev = list(range(len(b) + 1))
    for i in range(1, len(a) + 1):
        cur = [i] + [0] * len(b)
        ai = a[i - 1]
        for j in range(1, len(b) + 1):
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ai != b[j - 1]))
        prev = cur
    return prev[len(b)]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("pdf", help="产品产出的 *_textlayer.pdf")
    ap.add_argument("--tier", default=None, choices=["easy", "hard", "real"],
                    help="只判某一档；省略则按 truth.json 顺序全判")
    ap.add_argument("--keep-space", action="store_true",
                    help="保留空格参与比对（默认去空白）")
    args = ap.parse_args()

    T = json.load(open(os.path.join(HERE, "truth.json"), encoding="utf-8"))
    doc = pymupdf.open(args.pdf)

    tiers = T["tiers"]
    order = ["easy", "hard", "real"]
    if args.tier:
        order = [args.tier]

    pages = []
    for tname in order:
        for c in tiers[tname]["cases"]:
            pages.append((tname, c))

    if len(doc) < len(pages):
        print(f"⚠️ PDF 只有 {len(doc)} 页，truth 有 {len(pages)} 例；只判前 {len(doc)} 页")

    tot_ed = tot_len = exact = n = 0
    cur_tier = None
    for i, (tname, c) in enumerate(pages):
        if i >= len(doc):
            break
        if tname != cur_tier:
            print(f"\n--- 档位: {tname} ({tiers[tname]['desc']}) ---")
            print(f"{'案例':<22}{'字数':>5}{'编辑距':>7}{'字符正确率':>11}{'整行':>6}  识别结果")
            cur_tier = tname
        got_raw = doc[i].get_text().strip()
        got = got_raw if args.keep_space else norm(got_raw)
        want = c["text"] if args.keep_space else norm(c["text"])
        e = lev(got, want)
        acc = max(0.0, 1 - e / max(1, len(want)))
        same = got == want
        tot_ed += e
        tot_len += len(want)
        n += 1
        exact += 1 if same else 0
        flag = "YES" if same else "no"
        print(f"{c['file']:<22}{len(want):>5}{e:>7}{acc*100:>10.1f}%{flag:>6}  {got_raw[:34]!r}")

    print()
    if n:
        print(f"汇总：{n} 例，整行完全正确 {exact}/{n} = {exact/n*100:.1f}%")
        print(f"      字符级正确率 {(1 - tot_ed/max(1,tot_len))*100:.1f}%"
              f"（编辑距 {tot_ed} / 字符 {tot_len}）")

    if "measured_2026_11_14" in T:
        m = T["measured_2026_11_14"]
        print()
        print(f"历史参考（{m['model']}）: easy {m['easy']['char_acc']} / "
              f"hard {m['hard']['char_acc']} / real {m['real']['char_acc']}")


if __name__ == "__main__":
    main()
