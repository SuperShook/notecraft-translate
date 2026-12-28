# Chinese and mixed-script scan fixtures

Four 650×400pt pages, printed at CJK 14pt, origins (35,55+45×line), rasterized at
200dpi. CJK uses local Arial Unicode. MIX_MONO prints Courier at 14×5/6pt, making
ASCII advances exactly half the CJK pitch; MIX_PROP uses Helvetica at 14pt;
MIX_SMALL uses Helvetica at 10.5pt. CJK also includes full-width recognition
cases. The PDFs contain only scan images; no system font program is distributed.

`*_chartruth.json` records actual printed origins and advances before rasterizing,
including literal full-width characters. These are layout truth, not ink bounds.
Source and font SHA256 are recorded. Recreate scans, if needed, with a local CJK
font (recreation with a different font changes the truth):

```sh
python scripts/make_mixed_spacing_fixtures.py --font /ABS/cjk.ttf --output /ABS/new-fixtures
```

`baseline/` contains actual product PDFs and OCR spans from commit `7a68422`,
using PPOCRv6 models and product preprocessing/decoding/injection, with native
ONNX Runtime 1.28.0 replacing the Flutter plugin transport. The full-width and
case recognition errors are deliberately retained, not corrected using truth.

```sh
# pip install pymupdf pypdfium2
python scripts/verify_mixed_spacing.py --products fixtures/mixed-spacing/baseline --report mixed-report.json
```

The scorer verifies scan integrity, literal OCR text when spans are supplied,
native object count, two-parser text consistency and unchanged visible pixels.
It reports geometry for all matched characters AND for exactly recognized
nonspace lines, retaining substitutions and coverage. OCR errors and printed
origin errors are separate measurements. No desktop drag acceptance is implied.

To compare a future product, put one PDF per case in another directory, named
CJK.pdf, MIX_MONO.pdf, MIX_PROP.pdf, MIX_SMALL.pdf. Supply matching
`<case>_spans.json` to check literal OCR preservation as well. Keep these scans
and their truth unchanged.

Findings and limitations: [T7 investigation](../../docs/调查-中英混排与选区通用性.md).
