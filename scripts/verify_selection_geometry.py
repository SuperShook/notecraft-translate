#!/usr/bin/env python3
"""Compare actual PDF outputs across MuPDF/PDFium; no OCR truth substitution.

Dependencies: pymupdf, pypdfium2. Native hit tests are not desktop drag tests.
"""
import argparse
from contextlib import closing
import hashlib
import json
from pathlib import Path
import statistics
import subprocess
import sys

import pymupdf
import pypdfium2
from pypdfium2 import raw
import ctypes


def raster(path):
    # Isolate each rendering to avoid font-cache contamination between PDFs.
    code = "import pymupdf,hashlib,json,sys;d=pymupdf.open(sys.argv[1]);print(json.dumps([hashlib.sha256(p.get_pixmap(dpi=200).samples).hexdigest() for p in d]))"
    return json.loads(subprocess.check_output([sys.executable, '-c', code, str(path)], text=True))


def mupdf_pages(path):
    with pymupdf.open(path) as doc:
        assert not doc.is_repaired, 'PDF required repair'
        result = []
        for page in doc:
            lines = [line for block in page.get_text('rawdict')['blocks']
                     for line in block.get('lines', [])]
            chars = [(c['c'], c['origin']) for line in lines
                     for span in line['spans'] for c in span['chars']]
            result.append({'text': page.get_text(), 'lines': len(lines),
                           'spans': sum(len(line['spans']) for line in lines), 'chars': chars})
        return result


def verify(before, after, source):
    old, new = mupdf_pages(before), mupdf_pages(after)
    assert len(old) == len(new), 'Page count changed'
    page_reports = []
    with pypdfium2.PdfDocument(str(before)) as a, pypdfium2.PdfDocument(str(after)) as b:
        for pi, (aa, bb) in enumerate(zip(old, new)):
            for key in ('text', 'lines', 'spans'):
                assert aa[key] == bb[key], f'Page {pi}: MuPDF {key} changed'
            assert [c for c, xy in aa['chars']] == [c for c, xy in bb['chars']]
            mupdf_origin_error = max((abs(x-y) for (_, xy), (_, uv) in zip(aa['chars'], bb['chars'])
                                     for x, y in zip(xy, uv)), default=0)
            assert mupdf_origin_error < .02, 'MuPDF origins moved'
            with closing(a[pi]) as ap, closing(b[pi]) as bp:
                with closing(ap.get_textpage()) as at, closing(bp.get_textpage()) as bt:
                    assert at.get_text_range() == bt.get_text_range(), 'PDFium literal text changed'
                    count = at.count_chars()
                    assert count == bt.count_chars()
                    old_objects = sum(o.type == 1 for o in ap.get_objects())
                    new_objects = sum(o.type == 1 for o in bp.get_objects())
                    assert old_objects == new_objects, 'Text object count changed'
                    origin_error = 0
                    ascii_ratios = []
                    spaces = [0, 0, 0]
                    letters = [0, 0, 0]
                    for i in range(count):
                        cp = raw.FPDFText_GetUnicode(bt, i)
                        assert cp == raw.FPDFText_GetUnicode(at, i)
                        coords = []
                        for textpage in (at, bt):
                            x, y = ctypes.c_double(), ctypes.c_double()
                            assert raw.FPDFText_GetCharOrigin(textpage, i, x, y)
                            coords.append((x.value, y.value))
                        origin_error = max(origin_error, *(abs(x-y) for x, y in zip(*coords)))
                        old_box, box = at.get_charbox(i), bt.get_charbox(i)
                        if 32 <= cp <= 126 and old_box[2] > old_box[0]:
                            ascii_ratios.append((box[2]-box[0])/(old_box[2]-old_box[0]))
                            # Query an interior point of the corrected cell in both PDFs.
                            x = box[0] + (box[2]-box[0]) / 4
                            y = (box[1] + box[3]) / 2
                            hit_old, hit_new = at.get_index(x, y, 0, 0), bt.get_index(x, y, 0, 0)
                            bucket = spaces if cp == 32 else letters
                            bucket[0] += 1
                            bucket[1] += hit_old == i
                            bucket[2] += hit_new == i
                    assert origin_error < .02, 'PDFium origins moved'
                    query = next((line.strip()[:12] for line in bb['text'].splitlines() if len(line.strip()) >= 12), None)
                    if query:
                        with closing(at.search(query)) as sa, closing(bt.search(query)) as sb:
                            assert sa.get_next() == sb.get_next(), 'Search occurrence changed'
                    page_reports.append({'page': pi, 'lines': bb['lines'], 'spans': bb['spans'],
                        'pdfium_chars': count, 'literal_spaces': bt.get_text_range().count(' '),
                        'text_objects': new_objects, 'mupdf_origin_max_delta_pt': mupdf_origin_error,
                        'pdfium_origin_max_delta_pt': origin_error,
                        'ascii_box_width_ratio_median': statistics.median(ascii_ratios) if ascii_ratios else None,
                        'space_hits': {'tested': spaces[0], 'before_correct': spaces[1], 'after_correct': spaces[2]},
                        'ascii_hits': {'tested': letters[0], 'before_correct': letters[1], 'after_correct': letters[2]}})
    assert raster(source) == raster(before) == raster(after), 'Visible pixels changed'
    return {'mupdf_literal_text_equal': True, 'pdfium_literal_text_equal': True,
            'structure_equal': True, 'origins_equal': True, 'pixels_equal_at_200dpi': True,
            'pdfium_version': str(pypdfium2.PDFIUM_INFO), 'pages': page_reports,
            'desktop_drag_verified': False}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('before', 'after', 'source'):
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--report', type=Path)
    args = parser.parse_args()
    report = json.dumps(verify(args.before, args.after, args.source), ensure_ascii=False, indent=2)
    if args.report:
        args.report.write_text(report)
    print(report)
