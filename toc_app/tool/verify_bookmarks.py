# Independent verification of a bookmark+link write, using pypdf (outline and
# link annotations) and pypdfium2 (text layer) -- neither is our code path.
#
# Usage: py -3 tool/verify_bookmarks.py <source.pdf> <output.pdf>
import hashlib
import json
import sys

import pypdfium2 as pdfium
from pypdf import PdfReader


def outline_items(items):
    n = 0
    for it in items:
        if isinstance(it, list):
            n += outline_items(it)
        else:
            n += 1
    return n


def outline_titles(items, out, depth=1):
    for it in items:
        if isinstance(it, list):
            outline_titles(it, out, depth + 1)
        else:
            out.append((depth, str(it.title)))
    return out


def link_stats(reader):
    total = 0
    internal = 0
    per_page = []
    for i, page in enumerate(reader.pages):
        annots = page.get('/Annots')
        cnt = 0
        if annots:
            for a in annots:
                o = a.get_object()
                if o.get('/Subtype') != '/Link':
                    continue
                total += 1
                cnt += 1
                if '/Dest' in o or (o.get('/A') is not None and '/D' in o['/A'].get_object()):
                    internal += 1
        if cnt:
            per_page.append([i + 1, cnt])
    return total, internal, per_page


def stream_digest(reader, index):
    data = reader.pages[index].get_contents().get_data()
    return [len(data), hashlib.sha256(data).hexdigest()[:16]]


def text_counts(path, pages):
    doc = pdfium.PdfDocument(path)
    rows = []
    for i in pages:
        if i >= len(doc):
            rows.append([i + 1, None, None])
            continue
        tp = doc[i].get_textpage()
        rows.append([i + 1, tp.count_chars(), len(tp.get_text_range(0, tp.count_chars()).strip())])
    return rows


def main():
    src, out = sys.argv[1], sys.argv[2]
    rs = PdfReader(src)
    ro = PdfReader(out)
    links_out = link_stats(ro)
    links_src = link_stats(rs)
    sample = [0, 9, 10, 11, 199, len(rs.pages) - 1]
    sample = sorted({i for i in sample if 0 <= i < len(rs.pages) and i < len(ro.pages)})
    res = {
        'source': {'path': src, 'pages': len(rs.pages), 'outline_items': outline_items(rs.outline),
                   'links': links_src[0], 'internal_links': links_src[1]},
        'output': {'path': out, 'pages': len(ro.pages), 'outline_items': outline_items(ro.outline),
                   'links': links_out[0], 'internal_links': links_out[1],
                   'links_per_page': links_out[2][:12]},
        'output_outline_head': outline_titles(ro.outline, [])[:12],
        'content_stream_same': {},
        'text_chars_src': text_counts(src, sample),
        'text_chars_out': text_counts(out, sample),
    }
    for i in sample:
        res['content_stream_same'][str(i + 1)] = stream_digest(rs, i) == stream_digest(ro, i)
    res['all_content_streams_identical'] = all(res['content_stream_same'].values())
    res['text_layer_unchanged'] = res['text_chars_src'] == res['text_chars_out']
    print(json.dumps(res, ensure_ascii=True, indent=1))


main()
