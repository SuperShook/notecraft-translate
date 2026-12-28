#!/usr/bin/env python3
"""Independent mixed-layout scans with two CJK fonts and Standard14 Latin.

Fonts are local inputs and are not distributed. Printing origins and isolated
glyph ink are recorded before flattening; no OCR/candidate geometry is truth.
"""
import argparse
import hashlib
import json
from pathlib import Path

import numpy as np
import pymupdf

TEXTS = [
    '中文DNA混排需要可靠字距，标点和字母之间有不同留白。',
    '中文ＤＮＡ与DNA混排，保留同一字母的不同宽度。',
    '中文与标点，BRCT结构域结合，BRCT需要分段证据才能校准。',
    '可靠的文字对齐需要中文和English words共同验证，不能为一本书调参。',
]
LONG_TEXTS = [
    '中文DNA宽度判断应当依赖独立的原始扫描证据，连续汉字提供可靠的局部定位依据。',
    '中文标点和文字留白需要分别校准，BRCT结构域结合涉及许多不同的蛋白质分子，BRCT需要可靠定位。',
    '正常排版的中文正文提供多个连续字距锚点，English words的字体大小和字符宽度允许发生变化。',
]


def generate(font_paths, output, long_runs=False):
    output.mkdir(parents=True, exist_ok=True)
    for name, font_path, latin_name in [
        ('GEN_SONG_SERIF', font_paths[0], 'tiro'),
        ('GEN_HEITI_SANS', font_paths[1], 'helv'),
        ('GEN_SONG_MONO', font_paths[0], 'cour'),
    ]:
        if long_runs: name += '_LONG'
        page_width = 900 if long_runs else 650
        base_size = 12 if long_runs else 14
        texts = LONG_TEXTS if long_runs else TEXTS
        variable_row = 1 if long_runs else 2
        cjk, latin = pymupdf.Font(fontfile=str(font_path)), pymupdf.Font(fontname=latin_name)
        printed = pymupdf.open(); page = printed.new_page(width=page_width, height=270)
        page.insert_font(fontname='cjk', fontfile=str(font_path))
        isolated = pymupdf.open(); single = isolated.new_page(width=page_width, height=270)
        single.insert_font(fontname='cjk', fontfile=str(font_path))
        truth = []
        for ri, text in enumerate(texts):
            x, y, block, last_ascii = 35.0, 48.0 + 60 * ri, -1, False
            chars = []
            for char in text:
                is_ascii = 32 <= ord(char) <= 126
                if is_ascii and not last_ascii: block += 1
                scale = (1.0 if block % 2 == 0 else 1.25) if ri == variable_row else 1.25
                size = base_size * scale if is_ascii else base_size
                font, fontname = (latin, latin_name) if is_ascii else (cjk, 'cjk')
                advance = font.glyph_advance(ord(char)) * size
                if ri == variable_row and char == '，': advance *= .5
                page.insert_text((x, y), char, fontname=fontname, fontsize=size)
                single.insert_text((x, y), char, fontname=fontname, fontsize=size)
                bitmap = single.get_pixmap(dpi=200, alpha=False)
                rgb = np.frombuffer(bitmap.samples, np.uint8).reshape(bitmap.height, bitmap.width, 3).astype(np.int32)
                ink = (rgb[..., 0] * 299 + rgb[..., 1] * 587 + rgb[..., 2] * 114) < 150000
                _, columns = np.nonzero(ink)
                bounds = [int(columns.min()) * 72 / 200, (int(columns.max()) + 1) * 72 / 200] if len(columns) else None
                # Keep the registered fonts and reset only this glyph's content.
                content = single.get_contents()[-1]
                isolated.update_stream(content, b'')
                single.set_contents(content)
                chars.append({'c': char, 'origin_pt': [x, y], 'advance_pt': advance,
                              'ink_x_pt': bounds, 'font_size_pt': size})
                x += advance; last_ascii = is_ascii
            assert x < page_width - 20, (name, ri, x)
            truth.append({'text': text, 'chars': chars})
        bitmap = page.get_pixmap(dpi=200, alpha=False)
        scan = pymupdf.open(); scan.new_page(width=page_width, height=270).insert_image(page.rect, pixmap=bitmap)
        target = output / (name + '.pdf'); scan.save(target, garbage=4, deflate=True)
        data = {'book': name, 'dpi': 200, 'latin_font': latin_name,
                'cjk_font_sha256': hashlib.sha256(font_path.read_bytes()).hexdigest(),
                'scan_sha256': hashlib.sha256(target.read_bytes()).hexdigest(),
                'truth_kind': 'printed origins and isolated original-glyph raster ink', 'lines': truth}
        (output / (name + '_truth.json')).write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n')
        print(name, target.stat().st_size, 'bytes')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--song-font', type=Path, required=True)
    parser.add_argument('--heiti-font', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--long-runs', action='store_true')
    args = parser.parse_args()
    generate([args.song_font, args.heiti_font], args.output, args.long_runs)
