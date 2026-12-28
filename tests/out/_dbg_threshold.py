# -*- coding: utf-8 -*-
"""量化 A4 阈值的不确定性：同一个 span 的「首 2 个 CJK 期望位置」在两种
同样合法的排布模型下差多少？若超过 6pt，说明 6pt 阈值定义不足。"""
import sys, json
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import verify

truth = json.load(open(r"G:\OCRPDF\tests\fixtures\truth.json", encoding="utf-8"))
FONT = r"C:\Windows\Fonts\simhei.ttf"

print("%-46s %10s %10s %8s" % ("span", "模型A中心", "模型B中心", "差(pt)"))
worst = 0.0
for sl in truth["scan4.pdf"][:1]:
    for span in sl["spans"]:
        text = span["text"]
        x0, y0, x1, y1 = span["bbox_px"]
        w = verify.char_advance_weights(text, FONT)
        idx = [i for i, c in enumerate(text) if verify._CJK.match(c)][:2]
        start, stop = idx[0], idx[-1] + 1
        total = sum(w)
        # 模型 A：整段等比例拉伸（契约 §4.1 的逐字铺宽）
        a0 = x0 + (x1 - x0) * (sum(w[:start]) / total)
        a1 = x0 + (x1 - x0) * (sum(w[:stop]) / total)
        # 模型 B：自然宽度左对齐（max_stretch_ratio 超限时的退回路径）
        em = (y1 - y0) / 0.86
        b0 = x0 + sum(w[:start]) * em
        b1 = x0 + sum(w[:stop]) * em
        ca = (a0 + a1) / 2; cb = (b0 + b1) / 2
        d = abs(ca - cb) * 72.0 / 200.0
        worst = max(worst, d)
        print("%-46s %10.1f %10.1f %8.2f" % (text[:44], ca, cb, d))
print()
print("两模型最大差 = %.2f pt；A4 阈值 = 6.0 pt" % worst)
print("=> 若注入器走的是模型 B（自然宽度左对齐），A4 会把**正确**的实现判失败。"
      if worst > 6.0 else "=> 两模型差异小于阈值，暂不构成误判风险。")
