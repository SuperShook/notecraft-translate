# -*- coding: utf-8 -*-
"""ocrpdf.inject — 隐形可搜索文字层合成（契约 §4.1）。

公开 API 只有 :func:`inject_text_layer`。内部拆成三个纯职责模块：

* :mod:`._geom`   像素/显示/用户空间的坐标换算（契约 §3）
* :mod:`._layout` 逐字绝对定位与逐字铺宽
* :mod:`._font`   运行时字体子集化与 PDF 字体对象构造
* :mod:`._core`   页面遍历、幂等判定、overlay 嫁接
"""
from __future__ import annotations

from ._core import inject_text_layer

__all__ = ["inject_text_layer"]
__version__ = "0.1.0"
