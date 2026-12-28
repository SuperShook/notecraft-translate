#!/usr/bin/env python3
"""Test incremental TJ shifts against native extraction and PDF line structure.

The font is an independent constant-advance synthetic font. Positions are
controlled test inputs, not claims about character locations in scanned books.
"""
import argparse
import ctypes
import json
import re
from pathlib import Path

import pymupdf
import pypdfium2 as pdfium
from pypdfium2 import raw
import probe_selection_contours as contour
from verify_mixed_pipeline import native_chars


def make_base(path, scale):
    contour.TEXT = 'ABCDE'
    font_bytes = contour.make_font('cell')
    with pdfium.PdfDocument.new() as doc:
        page = doc.new_page(400, 200)
        buffer = ctypes.create_string_buffer(font_bytes)
        font = raw.FPDFText_LoadFont(doc, ctypes.cast(buffer, ctypes.POINTER(ctypes.c_ubyte)), len(font_bytes), 2, 1)
        assert font
        obj = raw.FPDFPageObj_CreateTextObj(doc, font, 20)
        assert obj
        chars = (ctypes.c_ushort * 6)(*map(ord, 'ABCDE'), 0)
        assert raw.FPDFText_SetText(obj, chars)
        matrix = raw.FS_MATRIX(scale, 0, 0, 1, 50, 80)
        assert raw.FPDFPageObj_SetMatrix(obj, ctypes.byref(matrix))
        assert raw.FPDFTextObj_SetTextRenderMode(obj, 3)
        raw.FPDFPage_InsertObject(page, obj)
        assert raw.FPDFPage_GenerateContent(page)
        doc.save(path)
        page.close()
        raw.FPDFFont_Close(font)


def apply_tj(base, out, shifts):
    with pymupdf.open(base) as doc:
        stream = doc[0].read_contents().decode('ascii')
        match = re.search(r'(?:\[\s*)?<([0-9a-fA-F]+)>\s*(?:\]\s*TJ|Tj)', stream)
        assert match and len(match[1]) == 20, stream
        codes = [match[1][i:i + 4] for i in range(0, 20, 4)]
        pieces = []
        for i, code in enumerate(codes):
            pieces.append('<' + code + '>')
            if i < len(shifts):
                pieces.extend(str(value) for value in shifts[i])
        replacement = '[' + ' '.join(pieces) + '] TJ'
        doc.update_stream(doc[0].get_contents()[0], (stream[:match.start()] + replacement + stream[match.end():]).encode())
        doc.save(out)


def probe(folder):
    folder.mkdir(parents=True, exist_ok=True)
    results = []
    patterns = {
        'none': [[], [], [], []],
        'single_minus99': [[-99], [], [], []],
        'single_minus100': [[-100], [], [], []],
        'single_minus101': [[-101], [], [], []],
        'each_minus99': [[-99]] * 4,
        'double_minus99': [[-99, -99], [], [], []],
        # Absolute correction targets are [0, .8, -.8, .8, 0] * scale.
        # TJ must encode adjacent differences with the PDF sign convention.
        'bounded_targets': [[-40], [80], [-80], [40]],
    }
    for scale in [1.0, .7, .5]:
        base = folder / ('base-' + str(scale) + '.pdf')
        make_base(base, scale)
        for name, shifts in patterns.items():
            path = folder / (name + '-' + str(scale) + '.pdf')
            apply_tj(base, path, shifts)
            chars, objects = native_chars(path)
            with pymupdf.open(path) as doc:
                lines = [line for block in doc[0].get_text('rawdict')['blocks'] for line in block.get('lines', [])]
                structure = [len(lines), sum(len(line['spans']) for line in lines)]
                mu_text = doc[0].get_text().strip()
            text = ''.join(c['c'] for c in chars)
            results.append({'pattern': name, 'scale': scale, 'pdfium_text': text, 'mupdf_text': mu_text,
                            'origins': [c['origin'][0] for c in chars], 'objects': objects, 'lines_spans': structure})
            if name in ['none', 'single_minus99', 'each_minus99', 'bounded_targets']:
                assert text == mu_text == 'ABCDE', results[-1]
                assert objects == 1 and structure == [1, 1], results[-1]
            if name in ['single_minus100', 'single_minus101', 'double_minus99']:
                assert text == 'A BCDE', results[-1]
                assert objects == 1 and structure == [1, 1], results[-1]
            if name == 'bounded_targets':
                wanted = [50 + (10 * i + e) * scale for i, e in enumerate([0, .8, -.8, .8, 0])]
                assert max(abs(c['origin'][0] - target) for c, target in zip(chars, wanted)) < .001
    return {'results': results, 'manual_drag_verified': False, 'scan_geometry_verified': False}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=Path('.tmp/t11-tj-probe'))
    parser.add_argument('--report', type=Path, required=True)
    args = parser.parse_args()
    result = probe(args.output)
    args.report.write_text(json.dumps(result, indent=2) + '\n')
    for row in result['results']:
        print(row['scale'], row['pattern'], repr(row['pdfium_text']), row['objects'], row['lines_spans'], row['origins'])
