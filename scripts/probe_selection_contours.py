#!/usr/bin/env python3
"""Probe advance/contour/LSB and native hit vs nearest-character selection.

Requires fonttools, pypdfium2. --library loads the product PDFium for the SAME
experiment. This measures API contracts; it does not simulate a GUI drag.
"""
import argparse
import ctypes
import hashlib
import io
import json
from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from pypdfium2 import raw
import pypdfium2


TEXT = 'DNA损伤应答，中英'
VARIANTS = ['cell', 'inset_zero_lsb', 'inset_matching_lsb']


def make_font(variant):
    cps = list(dict.fromkeys(map(ord, TEXT)))
    order = ['.notdef'] + [f'g{cp}' for cp in cps]
    builder = FontBuilder(256, isTTF=True)
    builder.setupGlyphOrder(order)
    builder.setupCharacterMap({cp: f'g{cp}' for cp in cps})
    glyphs, metrics = {}, {}
    for name in order:
        cp = int(name[1:]) if name != '.notdef' else 0
        advance = 128 if 32 <= cp <= 126 else 256
        left = 0 if variant == 'cell' else round(advance * .15)
        right = advance if variant == 'cell' else round(advance * .85)
        pen = TTGlyphPen(None)
        pen.moveTo((left, 0))
        pen.lineTo((right, 0))
        pen.lineTo((right, 256))
        pen.lineTo((left, 256))
        pen.closePath()
        glyphs[name] = pen.glyph()
        metrics[name] = (advance, left if variant == 'inset_matching_lsb' else 0)
    builder.setupGlyf(glyphs)
    builder.setupHorizontalMetrics(metrics)
    builder.setupHorizontalHeader(ascent=220, descent=-36)
    builder.setupOS2(sTypoAscender=220, sTypoDescender=-36, usWinAscent=220, usWinDescent=36)
    builder.setupNameTable({'familyName': 'ContourProbe' + variant, 'styleName': 'Regular',
                           'fullName': 'ContourProbe' + variant, 'psName': 'ContourProbe' + variant})
    builder.setupPost()
    builder.setupMaxp()
    output = io.BytesIO()
    builder.save(output)
    return output.getvalue()


def nearest_index(boxes, x, y, margin=8):
    # The algorithm read from the local pdfrx viewer: containment first, then
    # nearest rectangle within 8 PDF units. Recorded separately from native hit.
    best, distance = None, float('inf')
    for index, (left, right, bottom, top) in enumerate(boxes):
        if left <= x <= right and bottom <= y <= top:
            return index
        squared = max(left-x, 0, x-right)**2 + max(bottom-y, 0, y-top)**2
        if squared < distance:
            best, distance = index, squared
    return best if distance <= margin**2 else None


def probe(api, variant):
    font_bytes = make_font(variant)
    document = api.FPDF_CreateNewDocument()
    assert document
    page = api.FPDFPage_New(document, 0, 400, 200)
    assert page
    font_buffer = ctypes.create_string_buffer(font_bytes)
    font = api.FPDFText_LoadFont(document, ctypes.cast(font_buffer, ctypes.POINTER(ctypes.c_ubyte)), len(font_bytes), 2, 1)
    assert font
    textpage = None
    try:
        obj = api.FPDFPageObj_CreateTextObj(document, font, 20)
        assert obj
        units = (ctypes.c_ushort * (len(TEXT) + 1))(*map(ord, TEXT), 0)
        assert api.FPDFText_SetText(obj, units)
        matrix = raw.FS_MATRIX(1, 0, 0, 1, 30, 80)
        assert api.FPDFPageObj_SetMatrix(obj, ctypes.byref(matrix))
        assert api.FPDFTextObj_SetTextRenderMode(obj, 3)
        api.FPDFPage_InsertObject(page, obj)
        assert api.FPDFPage_GenerateContent(page)
        textpage = api.FPDFText_LoadPage(page)
        count = api.FPDFText_CountChars(textpage)
        assert count == len(TEXT)
        boxes, loose, origins = [], [], []
        for index, char in enumerate(TEXT):
            assert api.FPDFText_GetUnicode(textpage, index) == ord(char)
            values = [ctypes.c_double() for _ in range(4)]
            assert api.FPDFText_GetCharBox(textpage, index, *[ctypes.byref(v) for v in values])
            boxes.append([v.value for v in values])
            rect = raw.FS_RECTF()
            assert api.FPDFText_GetLooseCharBox(textpage, index, ctypes.byref(rect))
            loose.append([rect.left, rect.right, rect.bottom, rect.top])
            x, y = ctypes.c_double(), ctypes.c_double()
            assert api.FPDFText_GetCharOrigin(textpage, index, ctypes.byref(x), ctypes.byref(y))
            origins.append([x.value, y.value])
        assert api.FPDFText_CountRects(textpage, 3, 1) == 1
        selection = [ctypes.c_double() for _ in range(4)]
        assert api.FPDFText_GetRect(textpage, 0, *[ctypes.byref(v) for v in selection])
        points = [60.5, 61.5, 63.0]
        return {'variant': variant, 'text': TEXT, 'font_bytes': len(font_bytes),
                'text_objects': api.FPDFPage_CountObjects(page), 'origins': origins,
                'tight_boxes': boxes, 'loose_boxes': loose,
                'single_char_selection_rect': [v.value for v in selection],
                'hits_at_y90': [{'x': x, 'native_zero_tolerance': api.FPDFText_GetCharIndexAtPos(textpage, x, 90, 0, 0),
                                'nearest_rectangle_margin8': nearest_index(boxes, x, 90)} for x in points]}
    finally:
        if textpage:
            api.FPDFText_ClosePage(textpage)
        api.FPDF_ClosePage(page)
        api.FPDFFont_Close(font)
        api.FPDF_CloseDocument(document)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--library', type=Path)
    parser.add_argument('--report', type=Path)
    args = parser.parse_args()
    if args.library:
        api = ctypes.CDLL(str(args.library.resolve()))
        # Use the published ctypes ABI, but resolve every called function from
        # the requested library. Never mix handles between the two engines.
        for name in dir(raw):
            original = getattr(raw, name)
            if name.startswith('FPDF') and isinstance(original, ctypes._CFuncPtr):
                try:
                    function = getattr(api, name)
                except AttributeError:
                    continue
                function.argtypes, function.restype = original.argtypes, original.restype
        api.FPDF_InitLibrary()
    else:
        api = raw
    try:
        results = [probe(api, variant) for variant in VARIANTS]
        assert all(result['origins'] == results[0]['origins'] for result in results)
        assert all(result['loose_boxes'] == results[0]['loose_boxes'] for result in results)
        assert all(result['text_objects'] == 1 for result in results)
        report = {'engine': 'requested library' if args.library else 'pypdfium2 bundled PDFium',
                  'engine_binary_sha256': hashlib.sha256(args.library.read_bytes()).hexdigest() if args.library else None,
                  'bundled_pdfium_version': None if args.library else str(pypdfium2.PDFIUM_INFO),
                  'char_box_order': ['left', 'right', 'bottom', 'top'],
                  'selection_rect_order': ['left', 'top', 'right', 'bottom'],
                  'origins_equal': True, 'loose_boxes_equal': True, 'desktop_drag_verified': False,
                  'results': results}
        body = json.dumps(report, ensure_ascii=False, indent=2) + '\n'
        if args.report:
            args.report.write_text(body, encoding='utf-8')
        print(body)
    finally:
        if args.library:
            api.FPDF_DestroyLibrary()
