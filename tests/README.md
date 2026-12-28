# P0 验收套件

契约 §4.3 \`verify_layer\` 与 §5 A1–A7 七条断言的机器实现。

## 跑法

    python tests/run_acceptance.py              # 全套，退出码 0/1
    python tests/run_acceptance.py -v           # 附带每条 detail（JSON）
    python tests/run_acceptance.py --json r.json
    python tests/run_acceptance.py --subject reference   # 用测试专用参考实现跑
    python tests/run_acceptance.py --subject product     # 强制用产品实现

退出码：**0 = 无 FAIL**（SKIP 不算失败），**1 = 有 FAIL 或套件本身跑不起来**。

## 目录

    tests/
      run_acceptance.py         入口：PASS/FAIL/SKIP 表 + 汇总 + 退出码
      acceptance/
        env.py                  sys.path / TMP 引导（必须最先 import）
        coords.py               契约 §3 坐标换算的权威实现 + 往返自检
        verify.py               verify_layer() 与 A1–A7 各条 check
      reference/
        ref_inject.py           测试专用参考合成器（**非产品代码**）
      fixtures/
        build_fixtures.py       生成扫描件、退化图、真值
        truth.json              每页 span 真值（bbox_px 为显示方向像素框）
        scan4.pdf               4 页扫描件，rot 各一，其中一页 MediaBox 原点 (20,20)
        roto8.pdf               8 页，rot×原点 全覆盖
        degraded/               5 档退化图：清晰/小字/模糊/JPEG/歪斜
      out/                      运行产物（可随时删）

## 为什么要有 reference/ref_inject.py

产品 \`ocrpdf.inject\` 未就绪时，A1–A6 会全部 SKIP，套件就等于**从未被验证过**。
参考实现按契约 §3.2 走一遍最小可行路径，让套件始终有一条已知能过的样本
（\`--subject reference\` 应为 9/9 PASS）。它是**测试夹具**，不是产品实现，
产品代码不得 import 它。

## 产品模块缺失时的行为

\`ocrpdf.inject\` / \`ocrpdf.ocr\` 缺失或导入失败时**不崩**：对应断言标 SKIP 并写明原因，
其余断言照跑。这是硬要求——三个模块并行开发，套件必须能在半成品状态下使用。

## 坐标语义（最容易错的地方）

三个坐标系，全文只用这三个名字：

| 名字 | 含义 |
|---|---|
| **PX** | 显示方向位图像素，原点左上，y 向下，由 \`source.dpi\` 渲染得到 |
| **DISPLAY** | 显示空间 pt（应用 /Rotate 之后），原点左上，y 向下 |
| **USER** | 用户空间（未旋转，/MediaBox 坐标系），原点左下，y 向上 |

实测结论（\`tests/out/_dbg_space.py\` 可复现）：**PyMuPDF 与 PDFium 的读回坐标
既不是 DISPLAY 也不是 USER**，而是「未旋转、MediaBox 原点归零、y 向下」的第四种空间。
拿 \`search_for\` 的返回值直接和 DISPLAY 比会随 /Rotate 变化，必须走
\`coords.expected_reading_rect()\`（PX → DISPLAY → USER → 读回）。

## 素材真值的含义

\`truth.json\` 里的 \`bbox_px\` 是**墨迹框**（笔画外接框），不是 em 框。
所以字号不能拿框高乘系数猜，必须按字体真实字形墨迹高反解。
\`build_fixtures.py\` 的 \`selfcheck()\` 会渲染每一页，验证真值框确实贴在墨迹上、
且页面没有文字层——素材错了，后面所有断言都是错的。
