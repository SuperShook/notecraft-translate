#!/usr/bin/env python3
"""Exercise the real Dart det preprocessing/postprocessing and PDF injector.
OCR transcription is replaced with fixture truth to isolate positioning; the
ONNX detector bytes must equal the model's committed Git LFS SHA-256.
"""
from pathlib import Path
import argparse, hashlib, json, subprocess, sys, statistics, os
import numpy as np
from PIL import Image
import pymupdf
import pypdfium2

ROOT = Path(__file__).resolve().parents[1]
EXPECTED_MODEL_SHA = 'd2a7720d45a54257208b1e13e36a8479894cb74155a5efe29462512d42f49da9'
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--dart', default='dart', help='Dart executable (dartvm for --kernel)')
parser.add_argument('--packages', type=Path, default=ROOT / 'flutter_ocr/.dart_tool/package_config.json')
parser.add_argument('--kernel', type=Path, help='Optional precompiled harness for a minimal Dart SDK')
parser.add_argument('--model', type=Path, default=ROOT / 'flutter_ocr/assets/models/ch_PP-OCRv4_det_infer.onnx')
parser.add_argument('--pdfium', type=Path, help='PDFium library, defaults to the pypdfium2 bundled library')
parser.add_argument('--output', type=Path, default=ROOT / '.tmp/geometry_validation')
ARGS = parser.parse_args()
WORK = ARGS.output.resolve()
WORK.mkdir(parents=True, exist_ok=True)
MODEL = ARGS.model.resolve()
if not MODEL.is_file() or hashlib.sha256(MODEL.read_bytes()).hexdigest() != EXPECTED_MODEL_SHA:
    parser.error('Missing or incorrect detector model; fetch the Git LFS model (SHA-256 ' + EXPECTED_MODEL_SHA + ').')
if ARGS.pdfium:
    library = ARGS.pdfium.resolve()
else:
    import pypdfium2_raw
    filename = {'darwin': 'libpdfium.dylib', 'win32': 'pdfium.dll'}.get(sys.platform, 'libpdfium.so')
    library = Path(pypdfium2_raw.__file__).parent / filename
if not library.is_file():
    parser.error('PDFium library missing; pass --pdfium.')
ENV = dict(os.environ, PDFIUM_DLL=str(library))
if ARGS.kernel:
    COMMAND = [ARGS.dart, '--disable-dart-dev', str(ARGS.kernel.resolve())]
else:
    COMMAND = [ARGS.dart, '--packages=' + str(ARGS.packages.resolve()),
               str(ROOT / 'scripts/text_layer_geometry_harness.dart')]

def run(*args):
    p = subprocess.run([*COMMAND, *map(str, args)],
                       cwd=ROOT, env=ENV, text=True, capture_output=True)
    if p.returncode:
        raise RuntimeError(p.stdout + p.stderr)
    return p.stdout.strip()


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False), encoding='utf-8')


def full_width(text):
    return all(0x3400 <= ord(c) <= 0x9fff or 0x3001 <= ord(c) <= 0x303f or
               0xff01 <= ord(c) <= 0xff60 for c in text)


def raster_hash(pdf_path):
    # Keep the raster check independent of text extraction and native OCR/PDF
    # libraries loaded in this process. Render all three files identically.
    code = 'import pymupdf, hashlib, sys; d=pymupdf.open(sys.argv[1]); p=d[0]; bitmap=p.get_pixmap(); print(hashlib.sha256(bitmap.samples).hexdigest())'
    return subprocess.check_output([sys.executable, '-c', code, str(pdf_path)], text=True).strip()


def geometry(pdf_path, expected_chars):
    with pymupdf.open(pdf_path) as doc:
        text = doc[0].get_text()
        lines = [line for block in doc[0].get_text('rawdict')['blocks']
                 for line in block.get('lines', [])]
        chars = [(ch['c'], ch['bbox'][0]) for line in lines
                 for span in line['spans'] for ch in span['chars']
                 if not ch['c'].isspace()]
        assert ''.join(c for c, x in chars) == ''.join(c for c, x in expected_chars), (
            'Unexpected character sequence', text[:200])
        errors = [abs(actual[1] - truth[1]) for actual, truth in zip(chars, expected_chars)]
        pixel_sha256 = raster_hash(pdf_path)
        result = {'text': text, 'lines': len(lines), 'spans': sum(len(l['spans']) for l in lines),
                  'median_pt': statistics.median(errors), 'mean_pt': statistics.mean(errors),
                  'chars': len(chars), 'errors': errors, 'pixel_sha256': pixel_sha256}
    native = pypdfium2.PdfDocument(str(pdf_path))
    page = native[0]
    tp = page.get_textpage()
    result['pdfium_text'] = tp.get_text_range()
    result['text_objects'] = sum(1 for o in page.get_objects() if o.type == 1)
    tp.close(); page.close(); native.close()
    return result


def main():
    import onnxruntime as ort
    opts = ort.SessionOptions()
    opts.intra_op_num_threads = 2
    opts.inter_op_num_threads = 1
    session = ort.InferenceSession(str(MODEL), sess_options=opts, providers=['CPUExecutionProvider'])
    print(run('unit'), flush=True)
    reports = []
    for book in ['F1', 'F2', 'F8b', 'S1']:
        truth = json.loads((ROOT / 'fixtures' / (book + '_truth.json')).read_text())
        image = Image.open(ROOT / 'fixtures' / book / 'p0001.png').convert('RGB')
        rgb = WORK / (book + '.rgb'); rgb.write_bytes(image.tobytes())
        row = {'width': image.width, 'height': image.height, 'rgb': str(rgb)}
        image_json = WORK / (book + '.image.json'); write_json(image_json, row)
        tensor_path = WORK / (book + '.tensor.bin')
        plan = json.loads(run('det-preprocess', image_json, tensor_path))
        tensor = np.fromfile(tensor_path, np.float32).reshape(1, 3, plan['dstH'], plan['dstW'])
        prediction = session.run(None, {session.get_inputs()[0].name: tensor})[0]
        assert tuple(prediction.shape[-2:]) == (plan['dstH'], plan['dstW'])
        prediction_path = WORK / (book + '.prediction.bin'); prediction.astype(np.float32).tofile(prediction_path)
        plan_path = WORK / (book + '.plan.json'); write_json(plan_path, plan)
        points = json.loads(run('det-postprocess', prediction_path, plan_path))
        spans, expected = [], []
        truth_lines = [l for b in truth['pages'][0]['blocks'] for l in b['lines']
                       if full_width(l['text'])]
        for p in points:
            box = [min(p[::2]), min(p[1::2]), max(p[::2]), max(p[1::2])]
            matched = []
            for l in truth_lines:
                x0, y0, x1, y1 = l['bbox']
                overlap = max(0, min(box[2], x1) - max(box[0], x0))
                center_error = abs((box[1] + box[3] - y0 - y1) / 2)
                if overlap >= (x1 - x0) * 0.8 and center_error <= max(y1-y0, box[3]-box[1]) * 0.35:
                    matched.append(l)
            if not matched:
                continue
            matched.sort(key=lambda l: l['bbox'][0])
            text = ''.join(l['text'] for l in matched)
            span_truth = []
            for l in matched:
                # These particular fixture lines contain only full-width CJK.
                # Their generation uses an equal advance and records its exact
                # total width; no substitute font or Adobe OCR layer is used.
                x0, y0, x1, y1 = l['bbox']; pitch = (x1-x0)/len(l['text'])
                assert abs(pitch-round(pitch)) < 1e-6
                span_truth.extend((c, (x0+i*pitch)*72/truth['dpi']) for i,c in enumerate(l['text']))
            spans.append({'text': text, 'bbox_px': box, 'truth': span_truth})
            expected.extend(span_truth)
        assert spans, book + ': no unambiguous truth lines match the detector'
        batch = WORK / (book + '.batch.json'); write_json(batch, [dict(row, spans=spans)])
        candidate_spans = json.loads(run('refine', batch))[0]['spans']
        eligible_indices = []
        offset = 0
        for span in candidate_spans:
            if 'text_layer_bbox_px' in span:
                eligible_indices.extend(range(offset, offset + len(span['text'])))
            offset += len(span['text'])
        page = {'page_index': 0, 'source': {'dpi': truth['dpi']}, 'rotation': 0,
                'media_box': [0, 0, image.width*72/truth['dpi'], image.height*72/truth['dpi']]}
        baseline_json = WORK / (book + '.baseline.spans.json')
        candidate_json = WORK / (book + '.candidate.spans.json')
        write_json(baseline_json, dict(page, spans=spans))
        write_json(candidate_json, dict(page, spans=candidate_spans))
        baseline_pdf = WORK / (book + '.baseline.pdf')
        candidate_pdf = WORK / (book + '.candidate.pdf')
        source = ROOT / 'fixtures' / (book + '_p1.pdf')
        print(book, run('inject', source, baseline_json, baseline_pdf), flush=True)
        print(book, run('inject', source, candidate_json, candidate_pdf), flush=True)
        a = geometry(baseline_pdf, expected); b = geometry(candidate_pdf, expected)
        for key in ['text', 'pdfium_text', 'lines', 'spans', 'text_objects', 'pixel_sha256', 'chars']:
            assert a[key] == b[key], (book, key, a[key], b[key])
        assert b['text_objects'] == len(spans), (book, 'one object per OCR span')
        assert raster_hash(source) == b['pixel_sha256']
        # Check every eligible line in aggregate, not just a whole-page median
        # that can hide regressions among unrefined lines.
        assert eligible_indices, (book, 'no lines were refined')
        line_regressions = []
        offset = 0
        for span in candidate_spans:
            end = offset + len(span['text'])
            if 'text_layer_bbox_px' in span:
                line_regressions.append(statistics.mean(b['errors'][offset:end]) - statistics.mean(a['errors'][offset:end]))
            else:
                assert a['errors'][offset:end] == b['errors'][offset:end], (book, 'fallback line changed')
            offset = end
        assert max(line_regressions) <= 0.1, (book, 'refined line regressed by more than 0.1pt', max(line_regressions))
        if eligible_indices:
            a_eligible = [a['errors'][i] for i in eligible_indices]
            b_eligible = [b['errors'][i] for i in eligible_indices]
            assert statistics.mean(b_eligible) < statistics.mean(a_eligible), book
        report = {'book': book, 'detected_boxes': len(points), 'tested_spans': len(spans),
                  'refined_spans': sum('text_layer_bbox_px' in s for s in candidate_spans),
                  'chars': a['chars'], 'lines': a['lines'], 'spans': a['spans'],
                  'before_median_pt': a['median_pt'], 'after_median_pt': b['median_pt'],
                  'before_mean_pt': a['mean_pt'], 'after_mean_pt': b['mean_pt'],
                  'before_bytes': baseline_pdf.stat().st_size, 'after_bytes': candidate_pdf.stat().st_size,
                  'text_equal_mupdf': True, 'text_equal_pdfium': True, 'one_object_per_span': True,
                  'pixels_unchanged': True,
                  'refined_before_median_pt': statistics.median(a_eligible),
                  'refined_after_median_pt': statistics.median(b_eligible),
                  'refined_before_mean_pt': statistics.mean(a_eligible),
                  'refined_after_mean_pt': statistics.mean(b_eligible),
                  'max_refined_line_regression_pt': max(line_regressions)}
        reports.append(report)
        print(json.dumps(report, ensure_ascii=False), flush=True)
    write_json(WORK / 'summary.json', reports)
    print('PASS: real-model geometry and actual product PDFs across all four fixture layouts.', flush=True)

if __name__ == '__main__':
    main()
