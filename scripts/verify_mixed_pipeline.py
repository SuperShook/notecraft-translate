#!/usr/bin/env python3
"""Independent PDFium/MuPDF and font inspection of T7 stepwise products.

Usage after flutter test test/pdf/mixed_pipeline_test.dart:
  python scripts/verify_mixed_pipeline.py --products .tmp/t7-ablation --report report.json
Requires pymupdf, pypdfium2, numpy, fontTools. This is not manual desktop acceptance.
"""
import argparse
from contextlib import closing
import ctypes
import difflib
import hashlib
import io
import json
import re
from pathlib import Path
import statistics

import numpy as np
import pymupdf
import pypdfium2 as pdfium
from pypdfium2 import raw
from fontTools.ttLib import TTFont

from verify_selection_geometry import raster
from verify_mixed_spacing import score

NAMES = ['CJK', 'MIX_MONO', 'MIX_PROP', 'MIX_SMALL', 'OCCURRENCES']
STEPS = ['baseline', 'step1', 'step2', 'step3']


def native_chars(path):
    with pdfium.PdfDocument(path) as doc, closing(doc[0]) as page, closing(page.get_textpage()) as tp:
        chars = []
        for i in range(tp.count_chars()):
            cp = raw.FPDFText_GetUnicode(tp, i)
            if cp in (10, 13):
                continue
            x, y = ctypes.c_double(), ctypes.c_double()
            assert raw.FPDFText_GetCharOrigin(tp, i, x, y)
            loose = raw.FS_RECTF()
            assert raw.FPDFText_GetLooseCharBox(tp, i, loose)
            chars.append({'c': chr(cp), 'origin': [x.value, y.value],
                          'Tf': raw.FPDFText_GetFontSize(tp, i),
                          'tight': list(tp.get_charbox(i)),
                          'loose': [loose.left, loose.bottom, loose.right, loose.top]})
        return chars, sum(obj.type == 1 for obj in page.get_objects())


def fonts(path):
    result = []
    with pymupdf.open(path) as doc:
        for xref in range(1, doc.xref_length()):
            kind, value = doc.xref_get_key(xref, 'FontFile2')
            if kind != 'xref':
                continue
            data = doc.xref_stream(int(value.split()[0]))
            font = TTFont(io.BytesIO(data))
            result.append({'glyphs': font['maxp'].numGlyphs, 'bytes': len(data)})
            assert font['maxp'].numGlyphs <= 100 and len(data) <= 10240
            for gid, metric in font['hmtx'].metrics.items():
                glyph = font['glyf'][gid]
                if glyph.numberOfContours > 0:
                    assert metric[1] == glyph.xMin, 'LSB must equal contour xMin'
    return result


def occurrence_advances(path):
    """Read actual /W arrays and encoded occurrence CIDs from saved content."""
    with pymupdf.open(path) as doc:
        tables = {}
        for font in doc[0].get_fonts():
            descendant = int(re.search(r'\d+', doc.xref_get_key(font[0], 'DescendantFonts')[1]).group())
            kind, value = doc.xref_get_key(descendant, 'W')
            widths = doc.xref_object(int(value.split()[0])) if kind == 'xref' else value
            numbers = list(map(int, re.findall(r'\d+', widths)))
            assert numbers[0] == 0
            tables[font[4]] = numbers[1:]
        rows = []
        for run in re.findall(r'BT(.*?)ET', doc[0].read_contents().decode('ascii'), re.S):
            resource = re.search(r'/(\w+)\s+[\d.]+\s+Tf', run).group(1)
            encoded = ''.join(re.findall(r'<([0-9A-Fa-f]+)>', run))
            rows.append([tables[resource][int(encoded[i:i+4], 16)] for i in range(0, len(encoded), 4)])
        return rows


def norm(c):
    return chr(ord(c) - 0xfee0) if 0xff01 <= ord(c) <= 0xff5e else c


def ink_errors(name, source, truth, before, after):
    # Use independent PRINTED origins and original scan pixels for scoring.
    # These cuts never use old or candidate PDF charRects.
    with pymupdf.open(source) as doc:
        pix = doc[0].get_pixmap(dpi=200, alpha=False)
        rgb = np.frombuffer(pix.samples, np.uint8).reshape(pix.height, pix.width, 3)
        ink = (rgb[..., 0].astype(float) * .299 + rgb[..., 1] * .587 + rgb[..., 2] * .114) < 150
    references = []
    for line in truth['lines']:
        for c in line['chars']:
            if c['c'].isspace():
                continue
            x, y = c['origin_pt']
            lo = max(0, int(x * 200 / 72))
            hi = min(pix.width, int((x + c['advance_pt']) * 200 / 72))
            band = ink[max(0, int((y - 18) * 200 / 72)):int((y + 1) * 200 / 72), lo:hi]
            cols = np.flatnonzero(band.any(axis=0))
            if len(cols):
                references.append({'c': c['c'], 'origin_x': x,
                    'ink': [(lo + cols[0]) * 72 / 200, (lo + cols[-1] + 1) * 72 / 200]})
    a = [c for c in before if not c['c'].isspace()]
    b = [c for c in after if not c['c'].isspace()]
    assert [c['c'] for c in a] == [c['c'] for c in b]
    matcher = difflib.SequenceMatcher(None, ''.join(norm(c['c']) for c in references), ''.join(norm(c['c']) for c in b), autojunk=False)
    errors = [[], []]
    fullwidth_origins = []
    for i, j, count in matcher.get_matching_blocks():
        for k in range(count):
            ref, actual = references[i+k], b[j+k]
            if 0xff01 <= ord(ref['c']) <= 0xff5e and 33 <= ord(actual['c']) <= 126:
                fullwidth_origins.append(abs(actual['origin'][0] - ref['origin_x']))
            for stage, chars in enumerate([a, b]):
                target, box = references[i+k]['ink'], chars[j+k]['tight']
                errors[stage].extend([abs(box[0] - target[0]), abs(box[2] - target[1])])
    return {'boundary_samples': len(errors[0]),
            'before_median_pt': statistics.median(errors[0]), 'after_median_pt': statistics.median(errors[1]),
            'before_mean_pt': statistics.mean(errors[0]), 'after_mean_pt': statistics.mean(errors[1]),
            'normalized_fullwidth_origin_samples': len(fullwidth_origins),
            'normalized_fullwidth_origin_median_pt': statistics.median(fullwidth_origins) if fullwidth_origins else None,
            'normalized_fullwidth_origin_max_pt': max(fullwidth_origins) if fullwidth_origins else None}


def verify(products, fixtures):
    report = {'manual_desktop_drag_verified': False, 'cases': []}
    for name in NAMES:
        folder = fixtures / ('occurrence-spacing' if name == 'OCCURRENCES' else 'mixed-spacing')
        source = folder / (name + '.pdf')
        truth = json.loads((folder / (name + '_chartruth.json')).read_text())
        expected = json.loads((folder / (name + '_ocr.json')).read_text())
        assert hashlib.sha256(source.read_bytes()).hexdigest() == expected['source_sha256']
        stage_chars, structures, texts, entries = [], [], [], []
        for step in STEPS:
            path = products / step / (name + '.pdf')
            chars, objects = native_chars(path)
            with pymupdf.open(path) as doc:
                lines = [l for block in doc[0].get_text('rawdict')['blocks'] for l in block.get('lines', [])]
                structure = [len(lines), sum(len(l['spans']) for l in lines)]
                text = doc[0].get_text()
            literal = '\n'.join(s['text'] for s in expected['pages'][0]['spans']) + '\n'
            assert text == literal
            assert ''.join(c['c'] for c in chars) == literal.replace('\n', '')
            assert objects == len(expected['pages'][0]['spans'])
            assert raster(source) == raster(path)
            entries.append({'step': step, 'fonts': fonts(path), 'objects': objects, 'lines_spans': structure,
                            'literal_text_equal': True, 'pixels_equal_at_200dpi': True})
            stage_chars.append(chars); structures.append(structure); texts.append(text)
        assert structures.count(structures[0]) == 4 and texts.count(texts[0]) == 4
        for current in stage_chars[1:]:
            assert len(current) == len(stage_chars[0])
            assert max(abs(c['origin'][1] - old['origin'][1]) for c, old in zip(current, stage_chars[0])) < .02
            assert max(abs(c['Tf'] - old['Tf']) for c, old in zip(current, stage_chars[0])) < .02
        origin_delta = max(abs(x['origin'][0] - y['origin'][0]) for x, y in zip(stage_chars[2], stage_chars[3]))
        loose_delta = max(abs(a - b) for x, y in zip(stage_chars[2], stage_chars[3]) for a, b in zip(x['loose'], y['loose']))
        assert origin_delta < .02
        assert occurrence_advances(products / 'step2' / (name + '.pdf')) == occurrence_advances(products / 'step3' / (name + '.pdf'))
        item = {'case': name, 'steps': entries, 'step3_origin_max_delta_pt': origin_delta,
                'step3_loose_box_max_delta_pt': loose_delta,
                'step3_occurrence_advances_equal': True,
                'ink_boundaries': ink_errors(name, source, truth, stage_chars[2], stage_chars[3])}
        if name != 'OCCURRENCES':
            item['origins'] = [score(name, folder, products / step) for step in STEPS]
        else:
            spans = json.loads((products / 'step2' / (name + '_spans.json')).read_text())[0]['spans']
            for row, baseline in zip(spans, expected['pages'][0]['spans']):
                metadata = row.get('text_layer_horizontal')
                full = metadata['fullwidth_indices'] if metadata else []
                assert full == baseline['expected_fullwidth_indices'], (row['text'], full)
                if metadata:
                    for i in full:
                        assert metadata['advances1000'][i] == 1000
            item['occurrence_widths_verified'] = True
        report['cases'].append(item)
    return report


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--products', type=Path, required=True)
    parser.add_argument('--fixtures', type=Path, default=Path('fixtures'))
    parser.add_argument('--report', type=Path, required=True)
    args = parser.parse_args()
    result = verify(args.products, args.fixtures)
    args.report.write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    for case in result['cases']:
        print(case['case'], case['ink_boundaries'], 'origins/advances unchanged:', case['step3_origin_max_delta_pt'])
