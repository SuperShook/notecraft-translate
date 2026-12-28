#!/usr/bin/env python3
"""Create scan-only spacing fixtures; the local CJK font is not distributed.

Requires pymupdf. Origins are recorded from the known printing layout BEFORE
rasterization. They are layout truth, not ink edges or OCR predictions.
"""
import argparse
import hashlib
import json
from pathlib import Path

import pymupdf


MIXED = [
    '酶，及下游的用于DNA修复、凋亡、检验点激活的蛋白机制。',
    'DNA损伤应答的一系列过程，由ATM、ATR参与调节。',
    '4.4.2 磷酸化的效应，涉及DNA修复及细胞周期。',
    '中文夹英文iiiWWW，英文夹中文DNA，继续正常排版。',
    '检测p53与BRCA1表达，比较RNA和DNA的变化。',
    '全角ＤＮＡ、ＡＴＭ及中文标点，保持原来的字符宽度。',
    '短标签A与B，中英文混排的标点：括号（DNA）及百分比50%。',
]
CJK = [
    '酶，及下游的用于修复、凋亡、检验点激活的蛋白机制。',
    '损伤应答的一系列过程，由蛋白激酶参与调节。',
    '磷酸化的效应，涉及修复及细胞周期。',
    '中文标点和汉字的墨迹宽度，并不等于排版步长。',
    '检测基因表达，比较不同细胞的变化。',
    '全角ＤＮＡ、ＡＴＭ及中文标点，保持原来的字符宽度。',
    '正常排版的留白：括号（修复）及百分比５０％。',
]


def generate(font_path, output, occurrence_only=False):
    output.mkdir(parents=True, exist_ok=True)
    cjk = pymupdf.Font(fontfile=str(font_path))
    cases = [('CJK', CJK, 'cour', 1.0),
             ('MIX_MONO', MIXED, 'cour', 5 / 6),
             ('MIX_PROP', MIXED, 'helv', 1.0),
             ('MIX_SMALL', MIXED, 'helv', .75)]
    if occurrence_only:
        cases = [('OCCURRENCES', [
            '检测DNA与ＤＮＡ损伤应答，比较半角ATM和全角ＡＴＭ的变化。',
            '重复D与Ｄ及数字50%和５０％，保留中文标点与空格。',
            '检测DNA与DNA损伤应答，比较半角ATM和半角ATM的变化。',
            '检测D N A与半角ATM损伤应答，比较字母间真实空格的排版。',
        ], 'helv', 1.0)]
    for name, texts, latin_name, latin_scale in cases:
        latin = pymupdf.Font(fontname=latin_name)
        printed = pymupdf.open()
        page = printed.new_page(width=650, height=400)
        page.insert_font(fontname='cjk', fontfile=str(font_path))
        truth = []
        for line_index, text in enumerate(texts):
            x, y = 35.0, 55.0 + line_index * 45
            chars = []
            for char in text:
                ascii_char = 32 <= ord(char) <= 126
                font, fontname = (latin, latin_name) if ascii_char else (cjk, 'cjk')
                size = 14.0 * latin_scale if ascii_char else 14.0
                advance = font.glyph_advance(ord(char)) * size
                page.insert_text((x, y), char, fontname=fontname, fontsize=size)
                chars.append({'c': char, 'origin_pt': [x, y],
                              'advance_pt': advance, 'font_size_pt': size})
                x += advance
            assert x < 630, (name, line_index, x)
            truth.append({'text': text, 'x': [c['origin_pt'][0] for c in chars],
                          'chars': chars})
        image = page.get_pixmap(dpi=200, alpha=False)
        scan = pymupdf.open()
        scan.new_page(width=650, height=400).insert_image(page.rect, pixmap=image)
        path = output / (name + '.pdf')
        scan.save(path, garbage=4, deflate=True)
        scan.close()
        printed.close()
        body = {'book': name, 'dpi': 200, 'page_size_pt': [650, 400],
                'latin_font': latin_name, 'latin_font_scale': latin_scale,
                'cjk_font_sha256': hashlib.sha256(font_path.read_bytes()).hexdigest(),
                'scan_sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
                'truth_kind': 'printed origins, not ink edges', 'lines': truth}
        (output / (name + '_chartruth.json')).write_text(
            json.dumps(body, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
        print(name, path.stat().st_size, 'bytes')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--font', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--occurrence-only', action='store_true')
    args = parser.parse_args()
    generate(args.font, args.output, args.occurrence_only)
