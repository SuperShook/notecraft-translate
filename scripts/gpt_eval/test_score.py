"""Regression checks for coordinate indexing and head/tail coverage."""
from contextlib import redirect_stdout
import importlib.util
import io
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import pymupdf

spec = importlib.util.spec_from_file_location('ocr_score', Path(__file__).with_name('score.py'))
score = importlib.util.module_from_spec(spec)
spec.loader.exec_module(score)


class ScoringTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.pdf = self.root / 'reference.pdf'
        with pymupdf.open() as doc:
            page = doc.new_page()
            page.insert_text((35, 70), 'Thin initial letters and wide words have several spaces', fontsize=14)
            chars = [c for b in page.get_text('rawdict')['blocks'] for l in b.get('lines', [])
                     for s in l['spans'] for c in s['chars']]
            truth = {'lines': [{'text': ''.join(c['c'] for c in chars), 'x': [c['bbox'][0] for c in chars]}]}
            (self.root / 'fixtures').mkdir()
            (self.root / 'fixtures' / 'INDEX_chartruth.json').write_text(json.dumps(truth))
            doc.save(self.pdf)

    def tearDown(self):
        self.temp.cleanup()

    def test_fakebook_identical_positions_have_zero_error_after_spaces(self):
        out = io.StringIO()
        with patch.object(score, 'ROOT', str(self.root)), redirect_stdout(out):
            score.cmd_fakebook(SimpleNamespace(book='INDEX', pdf=str(self.pdf), baseline=None))
        self.assertIn('中位=0.00 p90=0.00 行首=0.00 行尾=0.00', out.getvalue())

    def test_english_exact_match_includes_tail_of_matching_block(self):
        out = io.StringIO()
        with redirect_stdout(out):
            score.cmd_english(SimpleNamespace(pdf=str(self.pdf), orig=str(self.pdf), pages=1))
        self.assertIn('中位=0.00 p90=0.00 行首=0.00 行尾=0.00', out.getvalue())


if __name__ == '__main__':
    unittest.main()
