# Latin spacing regression scans

These fixtures contain rasterized PDF Standard 14 text. No font program is
distributed. SERIF uses Times-Roman (`tiro`), SANS uses Helvetica (`helv`), and
MONO uses Courier (`cour`), all printed at 14pt on a 650×500pt page, with origins
(35,65+50×line) and rasterized at 200dpi. Each PDF contains only the scan image.
The matching `_chartruth.json` records the original printed character origins,
including spaces, before rasterization. These are synthetic layout truth, not OCR.

`profiles.png` contains two lines of each family; `profiles.json` supplies the
line crops for the pure-Dart raster classifier tests. It uses a 600×500pt page,
origins (35,60), (35,110), (35,190), (35,240), (35,320), (35,370), and 14pt text.

Run actual OCR and the product injector before measuring the scan PDFs:

```sh
python scripts/gpt_eval/score.py fakebook --pdf /ABS/serif-product.pdf --book SERIF
python scripts/gpt_eval/score.py fakebook --pdf /ABS/sans-product.pdf --book SANS
python scripts/gpt_eval/score.py fakebook --pdf /ABS/mono-product.pdf --book MONO
```

The classifier does not recognize a precise font family. It accepts a horizontal
advance template only if word-gap evidence beats the existing equal-width layout.
