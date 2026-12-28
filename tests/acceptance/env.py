# -*- coding: utf-8 -*-
"""运行环境引导：解释器自带的库之外，把已装库目录接进 sys.path。

必须最先 import。所有 tests 侧脚本都从这里拿路径，避免各自硬编码。
"""

import os
import sys

PROJECT_ROOT = r"G:\OCRPDF"
SITE_DIR = os.path.join(PROJECT_ROOT, ".tmp", "site")
DEPS_DIR = os.path.join(PROJECT_ROOT, ".deps")
TESTS_DIR = os.path.join(PROJECT_ROOT, "tests")
FIXTURES_DIR = os.path.join(TESTS_DIR, "fixtures")
OUT_DIR = os.path.join(TESTS_DIR, "out")


def bootstrap():
    """设置 TMP/TEMP 与 sys.path。返回 None，可重复调用。"""
    for key in ("TMP", "TEMP"):
        os.environ[key] = os.path.join(PROJECT_ROOT, ".tmp")
    # 逆序插入，保证最终 sys.path 顺序是 SITE -> DEPS -> TESTS。
    # SITE 必须优先：.deps/PIL 是残缺的（缺 _imaging），而 .tmp/site 的 Pillow 可用。
    for path in (TESTS_DIR, DEPS_DIR, SITE_DIR):
        if path not in sys.path:
            sys.path.insert(0, path)
    for path in (FIXTURES_DIR, OUT_DIR):
        os.makedirs(path, exist_ok=True)


bootstrap()
