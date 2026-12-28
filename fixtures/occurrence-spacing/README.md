# 同行半角/全角 occurrence 扫描

OCCURRENCES.pdf 是 200dpi 纯扫描；OCCURRENCES_chartruth.json 在打印前记录 origins/advances。STHeiti Medium 仅本地生成，未分发字体程序。

同页包含半角 DNA/ATM 与全角 ＤＮＡ/ＡＴＭ、两个 D 的不同宽度、半角/全角 50%、全半角标点、真正的字母间空格。OCCURRENCES_ocr.json 保存产品 PPOCRv6 原识别文本和 CTC 候选；expected_fullwidth_indices 是独立打印真值的验收标注，拟合函数不读取它。

OCR 会把全角字母变成半角并可能输出字间空格。本次保留这些字符串，恢复 occurrence 宽度；真正印刷的字间空格行允许拒绝校准，防止误修。

生成：python scripts/make_mixed_spacing_fixtures.py --font /ABS/cjk.ttf --output /ABS/output --occurrence-only。不同字体可能产生不同 OCR/留白，不能覆盖扫描却保留旧 OCR/真值。
