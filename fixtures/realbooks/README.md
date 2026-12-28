# 真书测试样本（50 页）

| 文件 | 是什么 | 判卷用法 |
|---|---|---|
| `roskin50_scanlike.pdf` | 英文书 50 页，图像页无文字层 | 产品 OCR 输入 |
| `roskin50_orig.pdf` | 同一本书的 Adobe **原生排版层**版（1.5MB，无图） | `score.py english --orig` 参照（英文原生层=排版数据，可信） |
| `cancer50_notext.pdf` | 中文书 p50–100（51 页）扫描版，无文字层 | 产品 OCR 输入；判卷用 `score.py grid`（光栅网格，无需参照层）。它的 Adobe 层是早期 OCR，**禁止当中文真值** |

```bash
# 完整闭环示例（克隆后）
python scripts/gpt_eval/score.py grid     --pdf <cancer产物_textlayer.pdf> --pages 51
python scripts/gpt_eval/score.py english  --pdf <roskin产物_textlayer.pdf> --orig fixtures/realbooks/roskin50_orig.pdf --pages 50
```

基线数字（unclip2.0+v6，2026-11-16）：cancer 网格行尾 7.63pt（触发 4.3%）；
roskin 逐字中位 2.72pt / p90 7.30 / 行尾 1.65。
