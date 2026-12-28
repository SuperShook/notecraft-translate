#!/usr/bin/env python3
"""Compare identical OCR inputs on independent fonts/spacing layouts."""
import argparse
import difflib
import hashlib
import json
from pathlib import Path

import pymupdf
from verify_mixed_pipeline import native_chars, fonts
from verify_real_mixed_selection import summarize
from verify_selection_geometry import raster

NAMES = ['GEN_SONG_SERIF', 'GEN_HEITI_SANS', 'GEN_SONG_MONO',
         'GEN_SONG_SERIF_LONG', 'GEN_HEITI_SANS_LONG', 'GEN_SONG_MONO_LONG']


def fold(c):
    return chr(ord(c) - 0xfee0) if 0xff01 <= ord(c) <= 0xff5e else c


def category(c):
    if 0x3400 <= ord(c) <= 0x9fff: return 'cjk'
    if fold(c).isascii() and fold(c).isalnum(): return 'latin'
    return 'punctuation'


def verify(products, fixtures, *, require_initial_recovery=True):
    result = {'manual_desktop_verified': False, 'cases': []}
    for name in NAMES:
        source = fixtures / (name + '.pdf')
        truth = json.loads((fixtures / (name + '_truth.json')).read_text())
        frozen = json.loads((fixtures / (name + '_ocr.json')).read_text())
        assert hashlib.sha256(source.read_bytes()).hexdigest() == truth['scan_sha256'] == frozen['source_sha256']
        line_count = len(truth['lines'])
        assert line_count == len(frozen['pages'][0]['spans'])
        reports, outputs = [], []
        for mode in ['before', 'after']:
            path = products / name / (mode + '.pdf')
            chars, objects = native_chars(path)
            assert objects == line_count
            with pymupdf.open(path) as doc:
                assert not doc.is_repaired and len(doc) == 1
                lines = [l for b in doc[0].get_text('rawdict')['blocks'] for l in b.get('lines', [])]
                assert len(lines) == sum(len(l['spans']) for l in lines) == line_count
                literal = doc[0].get_text()
            assert literal == '\n'.join(row['text'] for row in frozen['pages'][0]['spans']) + '\n'
            assert ''.join(c['c'] for c in chars) == literal.replace('\n', '')
            assert raster(source) == raster(path)
            offset = 0; totals = {k: [] for k in ['cjk', 'latin', 'punctuation']}; origins = []; rows = []
            for expected, row in zip(truth['lines'], frozen['pages'][0]['spans']):
                actual = chars[offset:offset + len(row['text'])]; offset += len(row['text'])
                ref = [c for c in expected['chars'] if not c['c'].isspace()]
                out = [c for c in actual if not c['c'].isspace()]
                a, b = ''.join(fold(c['c']) for c in ref), ''.join(fold(c['c']) for c in out)
                matcher = difflib.SequenceMatcher(None, a, b, autojunk=False)
                errors = {k: [] for k in totals}
                for i, j, length in matcher.get_matching_blocks():
                    for k in range(length):
                        r, c = ref[i+k], out[j+k]
                        origins.append(abs(c['origin'][0] - r['origin_pt'][0]))
                        if r['ink_x_pt'] is not None:
                            error = abs(c['tight'][0] - r['ink_x_pt'][0]); kind = category(r['c'])
                            errors[kind].append(error); totals[kind].append(error)
                rows.append({'text': row['text'], 'normalized_text_match': a == b,
                    'substitutions': [{'kind': op, 'printed': a[i:ii], 'ocr': b[j:jj]}
                        for op, i, ii, j, jj in matcher.get_opcodes() if op != 'equal'],
                    'ink_left': {k: summarize(v) for k, v in errors.items()}})
            reports.append({'mode': mode, 'literal_equal': True, 'objects': objects,
                'fonts': fonts(path), 'ink_left': {k: summarize(v) for k, v in totals.items()},
                'printed_origins': summarize(origins), 'rows': rows})
            outputs.append(chars)
        assert [c['c'] for c in outputs[0]] == [c['c'] for c in outputs[1]]
        assert max(abs(a['origin'][1] - b['origin'][1]) for a, b in zip(*outputs)) < .02
        assert max(abs(a['Tf'] - b['Tf']) for a, b in zip(*outputs)) < .02
        before, after = reports
        for old, new in zip(before['rows'], after['rows']):
            assert old['substitutions'] == new['substitutions']
            for kind in old['ink_left']:
                a, b = old['ink_left'][kind], new['ink_left'][kind]
                assert a['count'] == b['count']
                if a['count']:
                    assert b['mean_pt'] <= a['mean_pt'] + .02, (name, new['text'], kind, a, b)
        if require_initial_recovery and name in ['GEN_SONG_MONO', 'GEN_SONG_MONO_LONG']:
            row = 1 if name.endswith('_LONG') else 2
            for kind in ['cjk', 'latin', 'punctuation']:
                assert after['rows'][row]['ink_left'][kind]['mean_pt'] < before['rows'][row]['ink_left'][kind]['mean_pt'] / 4
        result['cases'].append({'case': name, 'pixels_equal_at_200dpi': True, 'results': reports})
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--products', type=Path, default=Path('.tmp/t10-validation'))
    parser.add_argument('--fixtures', type=Path, default=Path('fixtures/mixed-generalization'))
    parser.add_argument('--report', type=Path, required=True)
    args = parser.parse_args()
    result = verify(args.products, args.fixtures)
    args.report.write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    for case in result['cases']:
        print(case['case'], [(r['mode'], r['ink_left']) for r in case['results']])
