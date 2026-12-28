"""OCR 文本清洗（契约 §4.2 / A7）。

三条规则，顺序有讲究：
1. 空白归一化（含全角空格 U+3000、NBSP）；
2. 数字串里的破折号变体归一成 ASCII "-"（WinOCR 把 "-" 读成 "一"）；
3. 去掉 CJK 字符之间的空格，但保留 CJK 与拉丁/数字之间的空格。
"""
from __future__ import annotations

_WS = " \t\r\n\f\v\u00a0\u3000\u200b\ufeff"

#: 视作 CJK 的码位区间（含 CJK 标点、假名、谚文、兼容表意文字）。
_CJK_RANGES = (
    (0x2E80, 0x2FDF),
    (0x3000, 0x303F),
    (0x3040, 0x30FF),
    (0x3100, 0x312F),
    (0x31C0, 0x31EF),
    (0x3200, 0x33FF),
    (0x3400, 0x4DBF),
    (0x4E00, 0x9FFF),
    (0xF900, 0xFAFF),
    (0xFE30, 0xFE4F),
    (0xFF01, 0xFF20),
    (0xFF3B, 0xFF40),
    (0xFF5B, 0xFF65),
    (0x20000, 0x2FA1F),
)

#: 会被当成连字符的字符（U+4E00「一」是 WinOCR 的典型误读）。
_DASHES = frozenset(
    "-\u2010\u2011\u2012\u2013\u2014\u2015\u2212\uFF0D\u00B7\uFF0E\u4E00\u30FC"
)


def is_cjk(ch: str) -> bool:
    """该字符是否属于 CJK 区（决定空格去留的判据）。"""
    code = ord(ch)
    for low, high in _CJK_RANGES:
        if low <= code <= high:
            return True
    return False


def _is_space(ch: str) -> bool:
    return ch in _WS or ch.isspace()


def _squeeze(s: str) -> str:
    """把任意空白折叠成单个半角空格。"""
    out = []
    for ch in s:
        if _is_space(ch):
            if out and out[-1] == " ":
                continue
            out.append(" ")
        else:
            out.append(ch)
    return "".join(out)


def _normalize_dashes(s: str) -> str:
    """数字-破折号-数字 时把破折号变体换成 "-"，并吃掉两侧空格。"""
    out = []
    n = len(s)
    i = 0
    while i < n:
        ch = s[i]
        if ch in _DASHES:
            j = i + 1
            while j < n and s[j] == " ":
                j += 1
            k = len(out) - 1
            while k >= 0 and out[k] == " ":
                k -= 1
            if k >= 0 and j < n and out[k].isdigit() and s[j].isdigit():
                del out[k + 1:]
                out.append("-")
                i = j
                continue
        out.append(ch)
        i += 1
    return "".join(out)


def _drop_cjk_gaps(s: str) -> str:
    """删掉「CJK 空格 CJK」里的空格，其余空格原样保留。"""
    out = []
    n = len(s)
    i = 0
    while i < n:
        ch = s[i]
        if ch == " ":
            j = i
            while j < n and s[j] == " ":
                j += 1
            prev = out[-1] if out else ""
            nxt = s[j] if j < n else ""
            if prev and nxt and is_cjk(prev) and is_cjk(nxt):
                i = j
                continue
            out.append(" ")
            i = j
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def clean_text(s: str) -> str:
    """清洗一段 OCR 文本；契约 A7 的 clean_text("合 同 编 号") == "合同编号"。"""
    if not isinstance(s, str):
        raise TypeError("clean_text 需要 str，收到 %r" % type(s).__name__)
    if not s:
        return ""
    text = _squeeze(s)
    text = _normalize_dashes(text)
    text = _drop_cjk_gaps(text)
    return _squeeze(text).strip()
