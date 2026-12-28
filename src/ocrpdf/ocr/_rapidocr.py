"""RapidOCR 通道（可选引擎，进程隔离）。

本通道只做进程编排：位图字节走 stdin 传给 _rapid_worker.py，结果 JSON 走 stdout。
不落盘——本机沙箱会拒绝在临时目录里写文件（PermissionError），而 RapidOCR
本身就接受 bytes，没必要落盘。
"""
from __future__ import annotations

import json
import os
import subprocess
import sys

_WORKER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "_rapid_worker.py")
_DEFAULT_TIMEOUT = 300.0


def recognize(image_bytes, *, timeout=_DEFAULT_TIMEOUT):
    """返回「行 -> 词」结构，坐标是入参位图的像素坐标。"""
    if not os.path.exists(_WORKER):
        raise RuntimeError("缺少 RapidOCR worker 脚本：%s" % _WORKER)

    environment = dict(os.environ)
    environment["PYTHONPATH"] = os.pathsep.join(entry for entry in sys.path if entry)
    environment["PYTHONIOENCODING"] = "utf-8"

    completed = subprocess.run(
        [sys.executable, "-X", "utf8", _WORKER],
        input=image_bytes,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        env=environment,
        timeout=timeout,
    )

    if completed.returncode != 0:
        detail = completed.stderr.decode("utf-8", "replace").strip()
        raise RuntimeError(
            "RapidOCR 子进程失败（exit=%s）：%s" % (completed.returncode, detail[-800:])
        )

    try:
        payload = json.loads(completed.stdout.decode("utf-8"))
    except ValueError as exc:
        raise RuntimeError(
            "RapidOCR 子进程返回非法 JSON：%r" % completed.stdout[:300]
        ) from exc
    return payload.get("lines", [])
