#!/usr/bin/env python3
"""Score visually reviewed scan ink, separately from native/MuPDF text boxes.

The oracle never comes from a candidate's boxes. Touching Latin letters are
groups; disconnected CJK strokes are reunited. Only individual reviewed glyphs
are scored. This is a selection-box test, not manual desktop acceptance.
"""
import argparse
import hashlib
import json
from pathlib import Path
import statistics

import pymupdf
from verify_mixed_pipeline import native_chars, fonts
from verify_selection_geometry import raster


def summarize(values):
    return {'count': len(values), 'median_pt': statistics.median(values) if values else None,
            'mean_pt': statistics.mean(values) if values else None,
            'max_pt': max(values) if values else None}


def score(path, expected, oracle):
    native, objects = native_chars(path)
    literal = ''.join(row['text'] for row in expected['pages'][0]['spans'])
    assert ''.join(c['c'] for c in native) == literal, 'PDFium literal differs from OCR'
    with pymupdf.open(path) as doc:
        assert not doc.is_repaired and len(doc) == 1
        lines = [line for b in doc[0].get_text('rawdict')['blocks'] for line in b.get('lines', [])]
        mu = [c for line in lines for span in line['spans'] for c in span['chars']]
        assert ''.join(c['c'] for c in mu) == literal
        assert len(lines) == sum(len(line['spans']) for line in lines) == objects == len(expected['pages'][0]['spans'])
    offsets, current = [], 0
    for row in expected['pages'][0]['spans']:
        offsets.append(current); current += len(row['text'])
    total = {k: [[], []] for k in ['ascii', 'cjk', 'fullwidth_punctuation']}
    per_line = []
    for row in oracle['rows']:
        original = expected['pages'][0]['spans'][row['span_index']]
        assert row['text'] == original['text']
        errors = {k: [[], []] for k in total}
        for group in row['groups']:
            assert group['text'] == ''.join(row['text'][i] for i in group['indices'])
            if len(group['indices']) != 1:
                continue
            i = group['indices'][0]
            if row['text'][i].isspace():
                continue
            char = row['text'][i]
            kind = ('ascii' if char.isascii() else 'cjk' if 0x3400 <= ord(char) <= 0x9fff
                    else 'fullwidth_punctuation')
            target = group['ink_left_px'] * 72 / oracle['dpi']
            index = offsets[row['span_index']] + i
            tight = abs(native[index]['tight'][0] - target)
            advance = abs(mu[index]['bbox'][0] - target)
            errors[kind][0].append(tight); errors[kind][1].append(advance)
            total[kind][0].append(tight); total[kind][1].append(advance)
        per_line.append({'span_index': row['span_index'], 'text': row['text'],
            'pdfium_tight': {k: summarize(v[0]) for k, v in errors.items()},
            'mupdf_advance_boxes': {k: summarize(v[1]) for k, v in errors.items()},
            'unreviewed_indices': row['unannotated_indices']})
    return {'sha256': hashlib.sha256(path.read_bytes()).hexdigest(), 'objects': objects,
        'pdfium_tight': {k: summarize(v[0]) for k, v in total.items()},
        'mupdf_advance_boxes': {k: summarize(v[1]) for k, v in total.items()},
        'lines': per_line, 'fonts': fonts(path), 'literal_text_equal': True}


def verify(before, after, fixtures):
    expected = json.loads((fixtures / 'zh_p10_ocr.json').read_text())
    oracle = json.loads((fixtures / 'zh_p10_inktruth.json').read_text())
    source = fixtures / 'zh_p10_scan.pdf'
    assert hashlib.sha256(source.read_bytes()).hexdigest() == oracle['source_sha256'] == expected['source_sha256']
    a, b = score(before, expected, oracle), score(after, expected, oracle)
    assert raster(source) == raster(before) == raster(after), '200dpi pixels changed'
    return {'truth_kind': oracle['truth_kind'], 'manual_desktop_verified': False,
        'pixels_equal_at_200dpi': True, 'before': a, 'after': b}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--before', type=Path, required=True)
    parser.add_argument('--after', type=Path, required=True)
    parser.add_argument('--fixtures', type=Path, default=Path('fixtures/mixed-spacing'))
    parser.add_argument('--report', type=Path, required=True)
    args = parser.parse_args()
    result = verify(args.before, args.after, args.fixtures)
    args.report.write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    for mode in ['before', 'after']:
        print(mode, 'native tight', result[mode]['pdfium_tight'], 'MuPDF advance', result[mode]['mupdf_advance_boxes'])
        for line in result[mode]['lines']:
            print(line['span_index'], 'tight CJK', line['pdfium_tight']['cjk'], 'advance CJK', line['mupdf_advance_boxes']['cjk'])
