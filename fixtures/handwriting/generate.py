#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成手写风格测试样本（三档难度）。

用法：
    python fixtures/handwriting/generate.py [--out fixtures/handwriting]

字体来源（跨平台回退）：
    Windows: C:/Windows/Fonts/{simkai.ttf, Inkfree.ttf, segoepr.ttf}
    macOS  : /System/Library/Fonts/Supplemental/{Kai.ttf, ...}（没有则跳过该档）

⚠️ 这些是**合成**样本，用于回归判卷（可复现、真值已知），
   **不代表真人手写识别率**。真人连笔/草书的识别率会更低。
"""
from __future__ import annotations
import argparse
import os
import random

try:
    from PIL import Image, ImageDraw, ImageFont, ImageFilter
except ImportError:
    raise SystemExit("需要 Pillow: pip install Pillow")

# 字体候选（按平台）
CAND_FONTS = [
    r"C:\Windows\Fonts\simkai.ttf",       # 楷体（中文）
    r"C:\Windows\Fonts\Inkfree.ttf",      # 英文手写体
    r"C:\Windows\Fonts\segoepr.ttf",      # 英文花体
    "/System/Library/Fonts/Supplemental/Kai.ttf",
    "/System/Library/Fonts/Supplemental/Chalkboard.ttf",
    "/System/Library/Fonts/Supplemental/Bradley Hand Bold.ttf",
]
FONTS = [p for p in CAND_FONTS if os.path.exists(p)]

ZH = [p for p in FONTS if "kai" in p.lower() or "kai" in os.path.basename(p).lower()]
EN = [p for p in FONTS if p not in ZH]

W, H = 1654, 400

# 档 1：工整（无变形）
EASY = [
    ("e1_kai_zh",       "今天天气很好我们去公园散步吧", 48, "zh", 0.0),
    ("e2_kai_zh2",      "会议记录明天下午三点开始",     48, "zh", 0.0),
    ("e3_inkfree_en",   "meeting notes tomorrow at three", 44, "en", 0.0),
    ("e4_inkfree_en2",  "buy milk and bread on the way home", 44, "en", 0.0),
    ("e5_script_en",    "remember to call John", 46, "en", 0.0),
]
# 档 2：倾斜 + 抖动
HARD = [
    ("h1_kai_tilt",   "今天的会议改到下午四点", 46, "zh", 3.5),
    ("h2_ink_jitter", "call the dentist tomorrow", 44, "en", 2.0),
    ("h3_script_big", "finish the report by friday", 46, "en", 4.0),
    ("h4_kai_small",  "笔记：记得买牛奶和面包", 34, "zh", 1.5),
]
# 档 3：强变形（笔压双描边 + 模糊 + 噪声）
REAL = [
    ("r1", "明天上午九点开会请准时参加", 40, "zh"),
    ("r2", "send the file to my email", 42, "en"),
    ("r3", "这本书我已经看完了", 44, "zh"),
    ("r4", "dont forget the meeting", 43, "en"),
]


def pick(pool, kind):
    p = ZH if kind == "zh" else EN
    if not p:
        return None
    return random.choice(p)


def draw_jittered(text, size, kind, tilt, seed):
    """逐字绘制：随机抖动 y + 旋转，模拟手写不稳。"""
    random.seed(seed)
    img = Image.new("RGB", (W, H), (252, 251, 248))
    x, y = 70, 130
    for ch in text:
        fp = pick(FONTS, kind)
        if fp is None:
            return None
        try:
            f = ImageFont.truetype(fp, size + random.randint(-2, 2))
        except OSError:
            continue
        tmp = Image.new("RGBA", (size * 3, size * 3), (0, 0, 0, 0))
        td = ImageDraw.Draw(tmp)
        cx = cy = size
        td.text((cx, cy), ch, font=f, fill=(18, 18, 22, 235))
        if tilt > 0:
            td.text((cx + 1, cy + 1), ch, font=f, fill=(18, 18, 22, 110))
        a = random.uniform(-tilt, tilt) if tilt else 0.0
        if a:
            tmp = tmp.rotate(a, resample=Image.BICUBIC, center=(cx, cy))
        img.paste(tmp, (int(x - cx), int(y + random.uniform(-tilt * 2, tilt * 2) - cy)), tmp)
        x += f.getlength(ch) + random.uniform(-1, 2) * (1 if tilt else 0)
    if tilt:
        img = img.filter(ImageFilter.GaussianBlur(0.45))
        px = img.load()
        for _ in range(2500):
            rx, ry = random.randint(0, W - 1), random.randint(0, H - 1)
            c = px[rx, ry]
            v = max(0, c[0] - random.randint(0, 28))
            px[rx, ry] = (v, v, v)
    return img


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.dirname(os.path.abspath(__file__)))
    args = ap.parse_args()

    if not FONTS:
        raise SystemExit("没找到任何手写风格字体，无法生成")

    made = 0
    for setname, cases, tilt_default in (("", EASY, 0.0), ("hard", HARD, None), ("real", REAL, None)):
        d = os.path.join(args.out, setname) if setname else args.out
        os.makedirs(d, exist_ok=True)
        for item in cases:
            if setname == "":
                name, text, size, kind, tilt = item
            elif setname == "hard":
                name, text, size, kind, tilt = item
            else:
                name, text, size, kind = item
                tilt = 5.0
            img = draw_jittered(text, size, kind, tilt or 0.0, seed=hash(name) & 0xFFFF)
            if img is None:
                print("SKIP", name, "(缺字体)")
                continue
            img.save(os.path.join(d, name + ".png"))
            made += 1
            print("made", name, repr(text[:20]))
    print(f"共生成 {made} 张 -> {args.out}")


if __name__ == "__main__":
    main()
