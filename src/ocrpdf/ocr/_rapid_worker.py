"""RapidOCR 子进程 worker。

RapidOCR(onnxruntime) 与 winrt 在同一进程里会原生崩溃（连异常都打不出），
所以这个通道必须独立进程运行。

协议：
- argv[1] 可选，是 JSON 选项（预留 {"init": {...}} 给 RapidOCR 构造参数）；
- stdin 是**原始位图字节**（不落盘：本机沙箱会拒绝临时目录写盘）；
- stdout 是一行 UTF-8 JSON：{"lines": [[{text,x,y,w,h,conf}, ...], ...]}。
"""
from __future__ import annotations

import json
import sys


def main():
    options = {}
    if len(sys.argv) > 1 and sys.argv[1]:
        options = json.loads(sys.argv[1])
    payload = sys.stdin.buffer.read()
    if not payload:
        raise SystemExit("worker 没有从 stdin 收到位图字节")

    from rapidocr_onnxruntime import RapidOCR

    engine = RapidOCR(**options.get("init", {}))
    result, _elapse = engine(payload)

    lines = []
    for item in result or []:
        box, text, score = item[0], item[1], item[2]
        if not text:
            continue
        xs = [float(point[0]) for point in box]
        ys = [float(point[1]) for point in box]
        lines.append(
            [
                {
                    "text": str(text),
                    "x": min(xs),
                    "y": min(ys),
                    "w": max(xs) - min(xs),
                    "h": max(ys) - min(ys),
                    "conf": float(score),
                }
            ]
        )

    sys.stdout.buffer.write(json.dumps({"lines": lines}, ensure_ascii=False).encode("utf-8"))
    sys.stdout.buffer.flush()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
