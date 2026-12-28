# 独立混排扫描回归

六页独立生成扫描，包含宋体/黑体与衬线/无衬线/等宽 Latin、长短中文段、同字不同全半宽、变字号、压缩标点与英文词。不是六本真实书。

*_truth.json 在 OCR 前记录打印起点与孤立原字形栅格墨迹；*_ocr.json 是实际 PPOCRv6/原生 ONNX Runtime 1.28.0 识别输入，baseline_pages 来自 fb0626a 的原混排 fitter。Unicode 不改写，OCR 丢失/替换字符同时记录于验证报告，评分只对齐相同字符。剩余误差见 docs/混排残余误差验证.json。

字体文件只作本地生成输入，仓库分发栅格扫描、真值和冻结 OCR。指定本地对应字体生成；字体 SHA256 保存在真值中，不需复制系统字体进仓库：

    python scripts/make_mixed_generalization_fixtures.py --song-font /path/to/Songti.ttc --heiti-font /path/to/Heiti.ttc --output /tmp/mixed-scans
    python scripts/make_mixed_generalization_fixtures.py --song-font /path/to/Songti.ttc --heiti-font /path/to/Heiti.ttc --output /tmp/mixed-scans --long-runs

提交的扫描和冻结 OCR 可直接跑，无需原字体或重跑识别：

    cd flutter_ocr
    flutter test --no-pub test/ocr/mixed_irregular_test.dart
    cd ..
    python scripts/verify_mixed_generalization.py --report generalization.json

测试写出 .tmp/t10-validation 下 before/after PDF；独立脚本核对源哈希、两个解析器原文字、行/span/对象数、200dpi 像素、字体程序预算、每行汉字/Latin/标点平均误差不回退。等宽变字号/压缩标点行另要求三类平均误差至少改善四倍。未恢复的高误差行保留在结果中。
