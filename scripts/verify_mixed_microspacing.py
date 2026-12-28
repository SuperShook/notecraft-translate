#!/usr/bin/env python3
"""Verify bounded refinements with native boxes, PDF structure and scan truth.

--baseline is optional: without it the unchanged-advance interval stage is
compared to the micro stage. A supplied baseline uses its before.pdf products.
"""
import argparse
import json
from pathlib import Path
import shutil

import pymupdf
from verify_mixed_pipeline import fonts, ink_errors, native_chars
from verify_mixed_generalization import NAMES, verify as verify_generalization
from verify_real_mixed_selection import verify as verify_real
from verify_selection_geometry import raster


def verify(products, baseline=None):
    cases = []
    compare = products / 'comparison'
    public = ['CJK', 'MIX_MONO', 'MIX_PROP', 'MIX_SMALL', 'OCCURRENCES']
    for name in ['ZH_P10'] + public + NAMES:
        folder = 'mixed-generalization' if name in NAMES else 'occurrence-spacing' if name == 'OCCURRENCES' else 'mixed-spacing'
        stem = 'zh_p10' if name == 'ZH_P10' else name
        fixture = Path('fixtures') / folder / (stem + '_ocr.json')
        data = json.loads(fixture.read_text())
        source = fixture.parent / (('zh_p10_scan' if name == 'ZH_P10' else name) + '.pdf')
        before = baseline / name / 'before.pdf' if baseline else products / name / 'intervals.pdf'
        after = products / name / 'micro.pdf'
        old, old_objects = native_chars(before)
        new, new_objects = native_chars(after)
        literal = '\n'.join(row['text'] for row in data['pages'][0]['spans']) + '\n'
        assert ''.join(c['c'] for c in old) == ''.join(c['c'] for c in new) == literal.replace('\n', '')
        structures = []
        for path in [before, after]:
            with pymupdf.open(path) as doc:
                assert not doc.is_repaired and len(doc) == 1
                assert doc[0].get_text() == literal
                lines = [line for block in doc[0].get_text('rawdict')['blocks'] for line in block.get('lines', [])]
                structures.append([len(lines), sum(len(line['spans']) for line in lines)])
        assert structures[0] == structures[1]
        assert old_objects == new_objects == len(data['pages'][0]['spans'])
        assert raster(source) == raster(before) == raster(after)
        spans = json.loads((products / name / 'micro-spans.json').read_text())[0]['spans']
        interval = json.loads((products / name / 'intervals-spans.json').read_text())[0]['spans']
        assert len(spans) == len(interval) == len(data['pages'][0]['spans'])
        index = 0
        changed = []
        max_delta = 0
        for row, control in zip(spans, interval):
            geometry = row.get('text_layer_horizontal', {})
            prior = control.get('text_layer_horizontal', {})
            assert row['text'] == control['text']
            assert geometry.get('fullwidth_indices', []) == prior.get('fullwidth_indices', [])
            for fullwidth in geometry.get('fullwidth_indices', []):
                assert geometry['advances1000'][fullwidth] == prior['advances1000'][fullwidth] == 1000
            count = len(row['text'])
            offsets = geometry.get('micro_offsets1000', [0] * (count + 1))
            assert len(offsets) == count + 1 and offsets[0] == offsets[-1] == 0
            assert all(abs(value) <= 95 for value in offsets)
            increments = [offsets[i] - offsets[i+1] for i in range(count)]
            assert all(abs(value) <= 95 for value in increments)
            if any(offsets):
                assert increments == geometry['micro_tj_equivalent1000']
                assert geometry['origin_px'] == prior['origin_px']
                assert geometry['pitch_px'] == prior['pitch_px']
                assert sum(geometry['advances1000']) == sum(prior['advances1000'])
                changed.append({'text': row['text'], 'offsets1000': offsets, 'tj_equivalent1000': increments})
            for i in range(count):
                delta = new[index+i]['origin'][0] - old[index+i]['origin'][0]
                expected = offsets[i] * geometry.get('pitch_px', 0) / 1000 * .36
                assert abs(delta - expected) < .02, (name, row['text'], i, delta, expected)
                assert abs(new[index+i]['origin'][1] - old[index+i]['origin'][1]) < .02
                assert abs(new[index+i]['Tf'] - old[index+i]['Tf']) < .02
                max_delta = max(max_delta, abs(delta))
            index += count
        assert index == len(new)
        entry = {'case': name, 'characters': len(new), 'objects': new_objects, 'lines_spans': structures[1],
                 'literal_text_equal': True, 'pixels_equal_at_200dpi': True, 'fonts': fonts(after),
                 'max_origin_shift_pt': max_delta, 'shift_limit_units': 95, 'changed_rows': changed}
        if name in public:
            truth = json.loads((fixture.parent / (name + '_chartruth.json')).read_text())
            entry['ink_boundaries'] = ink_errors(name, source, truth, old, new)
            assert entry['ink_boundaries']['after_mean_pt'] <= entry['ink_boundaries']['before_mean_pt'] + .02
        cases.append(entry)
        dest = compare / name
        dest.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(before, dest / 'before.pdf')
        shutil.copyfile(after, dest / 'after.pdf')
    real = verify_real(compare / 'ZH_P10' / 'before.pdf', compare / 'ZH_P10' / 'after.pdf', Path('fixtures/mixed-spacing'))
    for old_row, new_row in zip(real['before']['lines'], real['after']['lines']):
        for kind, old_values in old_row['pdfium_tight'].items():
            if old_values['count']:
                assert new_row['pdfium_tight'][kind]['mean_pt'] <= old_values['mean_pt'] + .02
    general = verify_generalization(compare, Path('fixtures/mixed-generalization'), require_initial_recovery=False)
    return {'baseline': str(baseline) if baseline else 'intervals stage', 'cases': cases,
            'real_page_reviewed_characters': real, 'independent_layouts': general,
            'manual_drag_verified': False, 'fresh_ocr_verified': False}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--products', type=Path, default=Path('.tmp/t11-validation'))
    parser.add_argument('--baseline', type=Path)
    parser.add_argument('--report', type=Path, required=True)
    args = parser.parse_args()
    result = verify(args.products, args.baseline)
    args.report.write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    for case in result['cases']:
        print(case['case'], 'changed rows:', len(case['changed_rows']), 'origin shift:', case['max_origin_shift_pt'])
    for mode in ['before', 'after']:
        print(mode, result['real_page_reviewed_characters'][mode]['pdfium_tight'])
