#!/usr/bin/env python3
"""Verify horizontal redistribution without allowing text/vertical regressions.

Dependencies: pymupdf, pypdfium2. Compare actual injector outputs from identical
OCR spans. Native selection checks do not imply packaged desktop acceptance.
"""
import argparse
from contextlib import closing
import ctypes
import hashlib
import json
from pathlib import Path
import struct

import pymupdf
import pypdfium2
from pypdfium2 import raw

from verify_selection_geometry import raster


def mupdf_lines(page):
    return [line for block in page.get_text('rawdict')['blocks']
            for line in block.get('lines', [])]


def verify(before, after, source):
    errors, pages, fonts = [], [], {}
    def check(condition, message):
        if not condition:
            errors.append(message)
    with pymupdf.open(before) as old, pymupdf.open(after) as new:
        check(len(old) == len(new), 'page count changed')
        for pi in range(min(len(old), len(new))):
            a, b = old[pi], new[pi]
            aa, bb = mupdf_lines(a), mupdf_lines(b)
            text_equal = a.get_text() == b.get_text()
            check(text_equal, f'page {pi}: MuPDF literal text changed')
            structure = (len(aa), sum(len(l['spans']) for l in aa))
            next_structure = (len(bb), sum(len(l['spans']) for l in bb))
            check(structure == next_structure, f'page {pi}: MuPDF lines/spans changed')
            edge_delta = y_delta = 0
            if text_equal and structure == next_structure:
                for al, bl in zip(aa, bb):
                    edge_delta = max(edge_delta, *(abs(al['bbox'][i] - bl['bbox'][i]) for i in [0, 2]))
                    ac = [c for s in al['spans'] for c in s['chars']]
                    bc = [c for s in bl['spans'] for c in s['chars']]
                    check([c['c'] for c in ac] == [c['c'] for c in bc], f'page {pi}: line text changed')
                    y_delta = max(y_delta, *(abs(x['origin'][1] - y['origin'][1]) for x, y in zip(ac, bc)))
            # Reader bbox quantization differs from PDF /W advances; allow one
            # 200dpi pixel plus float rounding, as in the native glyph tests.
            check(edge_delta < .361, f'page {pi}: line extent moved by {edge_delta}pt')
            check(y_delta < .02, f'page {pi}: baseline moved by {y_delta}pt')
            pages.append({'page': pi, 'mupdf_literal_text_equal': text_equal,
                'lines_spans_before': structure, 'lines_spans_after': next_structure,
                'line_edge_max_delta_pt': edge_delta, 'baseline_max_delta_pt': y_delta})
        # Count all embedded programs, including fonts loaded by the injector
        # but unused in page resources. Report per-program glyph counts.
        for xref in range(1, new.xref_length()):
            kind, value = new.xref_get_key(xref, 'FontFile2')
            if kind != 'xref':
                continue
            program = new.xref_stream(int(value.split()[0]))
            count = None
            for i in range(struct.unpack_from('>H', program, 4)[0]):
                at = 12 + 16 * i
                if program[at:at+4] == b'maxp':
                    offset = struct.unpack_from('>I', program, at + 8)[0]
                    count = struct.unpack_from('>H', program, offset + 4)[0]
            name = new.xref_get_key(xref, 'FontName')[1]
            fonts[hashlib.sha256(program).hexdigest()] = {
                'name': name, 'bytes': len(program), 'glyphs': count}
    with pypdfium2.PdfDocument(before) as old, pypdfium2.PdfDocument(after) as new:
        for pi, report in enumerate(pages):
            with closing(old[pi]) as a, closing(new[pi]) as b, closing(a.get_textpage()) as aa, closing(b.get_textpage()) as bb:
                report['pdfium_literal_text_equal'] = aa.get_text_range() == bb.get_text_range()
                check(report['pdfium_literal_text_equal'], f'page {pi}: PDFium literal text changed')
                report['pdfium_chars_before'] = aa.count_chars()
                report['pdfium_chars_after'] = bb.count_chars()
                objects = [sum(o.type == 1 for o in p.get_objects()) for p in [a, b]]
                report['text_objects_before_after'] = objects
                check(objects[0] == objects[1], f'page {pi}: native text object count changed')
                native_y_delta = size_delta = 0
                if report['pdfium_literal_text_equal']:
                    for i in range(aa.count_chars()):
                        cp = raw.FPDFText_GetUnicode(aa, i)
                        if cp in (10, 13):
                            continue
                        values = []
                        for textpage in [aa, bb]:
                            x, y = ctypes.c_double(), ctypes.c_double()
                            if raw.FPDFText_GetCharOrigin(textpage, i, x, y):
                                values.append(y.value)
                        if len(values) == 2:
                            native_y_delta = max(native_y_delta, abs(values[0] - values[1]))
                        size_delta = max(size_delta, abs(raw.FPDFText_GetFontSize(aa, i) - raw.FPDFText_GetFontSize(bb, i)))
                report['pdfium_baseline_max_delta_pt'] = native_y_delta
                report['Tf_max_delta_pt'] = size_delta
                check(native_y_delta < .02, f'page {pi}: native baseline moved')
                check(size_delta < .02, f'page {pi}: Tf changed')
    pixels_equal = raster(source) == raster(before) == raster(after)
    check(pixels_equal, 'visible pixels changed at 200dpi')
    return {'verified': not errors, 'errors': errors, 'pages': pages,
            'pixels_equal_at_200dpi': pixels_equal, 'embedded_fonts': list(fonts.values()),
            'embedded_font_bytes': sum(x['bytes'] for x in fonts.values()),
            'pdfium_version': str(pypdfium2.PDFIUM_INFO), 'desktop_drag_verified': False}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ['before', 'after', 'source']:
        parser.add_argument('--' + name, required=True)
    parser.add_argument('--report', type=Path)
    args = parser.parse_args()
    report = verify(args.before, args.after, args.source)
    body = json.dumps(report, ensure_ascii=False, indent=2)
    if args.report:
        args.report.write_text(body + '\n', encoding='utf-8')
    print(body)
    raise SystemExit(0 if report['verified'] else 1)
