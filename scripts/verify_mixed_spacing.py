#!/usr/bin/env python3
"""Score printed origins separately from OCR accuracy and selection ink edges.

Requires pymupdf, pypdfium2. Each fixture has ordered, widely separated lines.
Coordinates and text are filtered together. OCR substitutions are reported,
never silently used as geometric truth. This is not a desktop drag test.
"""
import argparse
from contextlib import closing
import difflib
import hashlib
import json
from pathlib import Path
import statistics

import pymupdf
import pypdfium2

from verify_selection_geometry import raster

CASES = ['CJK', 'MIX_MONO', 'MIX_PROP', 'MIX_SMALL']


def category(char):
    cp = ord(char)
    if 0x3400 <= cp <= 0x9fff:
        return 'cjk'
    if 32 <= cp <= 126:
        return 'ascii'
    return 'punctuation_or_fullwidth'


def summary(errors):
    return {'n': len(errors),
            'origin_abs_median_pt': statistics.median(map(abs, errors)) if errors else None,
            'origin_abs_p90_pt': sorted(map(abs, errors))[min(len(errors)-1, int(len(errors)*.9))] if errors else None,
            'origin_signed_median_pt': statistics.median(errors) if errors else None}


def score(name, fixtures, products):
    truth = json.loads((fixtures / (name + '_chartruth.json')).read_text(encoding='utf-8'))
    source = fixtures / (name + '.pdf')
    assert hashlib.sha256(source.read_bytes()).hexdigest() == truth['scan_sha256']
    with pymupdf.open(source) as scan:
        assert not scan.is_repaired and len(scan) == 1 and not scan[0].get_text().strip()
    with pymupdf.open(products / (name + '.pdf')) as doc:
        assert not doc.is_repaired and len(doc) == 1
        lines = [line for block in doc[0].get_text('rawdict')['blocks']
                 for line in block.get('lines', [])]
        literal_text = doc[0].get_text()
        spans_path = products / (name + '_spans.json')
        ocr_equal = None
        span_count = None
        if spans_path.exists():
            spans = json.loads(spans_path.read_text(encoding='utf-8'))[0]['spans']
            span_count = len(spans)
            ocr_equal = literal_text == '\n'.join(span['text'] for span in spans) + '\n'
            assert ocr_equal, (name, 'MuPDF literal text differs from OCR spans')
        with pypdfium2.PdfDocument(products / (name + '.pdf')) as native, \
                closing(native[0]) as page, closing(page.get_textpage()) as textpage:
            native_equal = textpage.get_text_range().replace('\r\n', '\n').rstrip('\n') == literal_text.rstrip('\n')
            assert native_equal, (name, 'two parsers disagree on literal text')
            object_count = sum(obj.type == 1 for obj in page.get_objects())
            if span_count is not None:
                assert object_count == span_count, (name, 'native text object count changed')
        pixels_equal = raster(source) == raster(products / (name + '.pdf'))
        assert pixels_equal, (name, 'visible pixels changed at 200dpi')
        assert len(lines) == len(truth['lines']), (name, 'line count changed')
        errors = {'all': [], 'cjk': [], 'ascii': [], 'punctuation_or_fullwidth': []}
        exact_line_errors = {key: [] for key in errors}
        reports = []
        exact_chars = reference_chars = 0
        for expected, actual in zip(truth['lines'], lines):
            # Whitespace has OCR/extraction conventions of its own. Exclude it
            # from GEOMETRY only, while retaining literal strings in the report.
            ref = [c for c in expected['chars'] if not c['c'].isspace()]
            out = [c for span in actual['spans'] for c in span['chars'] if not c['c'].isspace()]
            ref_text = ''.join(c['c'] for c in ref)
            out_text = ''.join(c['c'] for c in out)
            matcher = difflib.SequenceMatcher(None, ref_text, out_text, autojunk=False)
            assert matcher.ratio() >= .6, (name, 'unreliable line correspondence')
            matched, line_errors = 0, []
            for i, j, length in matcher.get_matching_blocks():
                for offset in range(length):
                    a, b = ref[i + offset], out[j + offset]
                    error = b['origin'][0] - a['origin_pt'][0]
                    errors['all'].append(error)
                    errors[category(a['c'])].append(error)
                    if ref_text == out_text:
                        exact_line_errors['all'].append(error)
                        exact_line_errors[category(a['c'])].append(error)
                    line_errors.append(error)
                    matched += 1
            substitutions = [
                {'operation': op, 'expected': ref_text[i:ii], 'actual': out_text[j:jj]}
                for op, i, ii, j, jj in matcher.get_opcodes() if op != 'equal']
            exact_chars += matched
            reference_chars += len(ref)
            reports.append({'expected_text': expected['text'],
                            'ocr_text': ''.join(c['c'] for span in actual['spans'] for c in span['chars']),
                            'matched_nonspace_chars': matched, 'expected_nonspace_chars': len(ref),
                            'substitutions': substitutions, 'geometry': summary(line_errors)})
        return {'case': name, 'product_sha256': hashlib.sha256((products / (name + '.pdf')).read_bytes()).hexdigest(),
                'mupdf_equals_ocr_spans': ocr_equal, 'pdfium_equals_mupdf_literal_text': native_equal,
                'text_objects': object_count, 'pixels_equal_at_200dpi': pixels_equal,
                'lines': len(lines), 'spans': sum(len(line['spans']) for line in lines),
                'exact_matched_nonspace_chars': exact_chars, 'reference_nonspace_chars': reference_chars,
                'matching_coverage': exact_chars / reference_chars,
                'geometry': {key: summary(value) for key, value in errors.items()},
                'geometry_on_exact_nonspace_lines': {key: summary(value) for key, value in exact_line_errors.items()},
                'line_results': reports}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fixtures', type=Path, default=Path('fixtures/mixed-spacing'))
    parser.add_argument('--products', type=Path, required=True)
    parser.add_argument('--report', type=Path)
    args = parser.parse_args()
    result = {'metric': 'printed horizontal origins; not ink bbox error',
              'desktop_drag_verified': False,
              'cases': [score(name, args.fixtures, args.products) for name in CASES]}
    body = json.dumps(result, ensure_ascii=False, indent=2) + '\n'
    if args.report:
        args.report.write_text(body, encoding='utf-8')
    print(body)
