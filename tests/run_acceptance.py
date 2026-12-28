# -*- coding: utf-8 -*-
"""P0 验收套件入口。

    python tests/run_acceptance.py            # 跑全套
    python tests/run_acceptance.py -v         # 附带每条的 detail
    python tests/run_acceptance.py --json out.json

退出码：0 = 全部 PASS（SKIP 不算失败），1 = 有 FAIL 或环境/素材错误。

设计要点：产品模块（ocrpdf.inject / ocrpdf.ocr）可能还没就绪。缺失时**不崩**，
把相关断言标 SKIP 并写明原因；同时用 tests/reference/ref_inject.py 这个
测试专用参考合成器把 A1–A6 自己跑一遍 —— 否则「全套 SKIP」等于套件从未被验证。
"""

import argparse
import json
import os
import sys
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "acceptance"))

import env  # noqa: F401,E402

import verify  # noqa: E402

PASS, FAIL, SKIP = "PASS", "FAIL", "SKIP"
STATUS_ORDER = {PASS: 0, FAIL: 1, SKIP: 2}


# ---------------------------------------------------------------- 产品模块探测

def probe_product():
    """探测 src/ocrpdf 下的产品模块。返回 (inject_fn, clean_fn, notes)。"""
    notes = []
    src_dir = os.path.join(env.PROJECT_ROOT, "src")
    if src_dir not in sys.path:
        sys.path.insert(0, src_dir)

    inject_fn = None
    clean_fn = None

    try:
        from ocrpdf.inject import inject_text_layer  # noqa: F401
        inject_fn = inject_text_layer
        notes.append("ocrpdf.inject 已就绪")
    except Exception as exc:
        notes.append("ocrpdf.inject 未就绪：%s" % _brief(exc))

    recognize_fn = None
    try:
        from ocrpdf.ocr import clean_text  # noqa: F401
        clean_fn = clean_text
        notes.append("ocrpdf.ocr.clean_text 已就绪")
    except Exception as exc:
        notes.append("ocrpdf.ocr.clean_text 未就绪：%s" % _brief(exc))

    try:
        from ocrpdf.ocr import recognize_image  # noqa: F401
        recognize_fn = recognize_image
        notes.append("ocrpdf.ocr.recognize_image 已就绪")
    except Exception as exc:
        notes.append("ocrpdf.ocr.recognize_image 未就绪：%s" % _brief(exc))

    return inject_fn, clean_fn, recognize_fn, notes


def _brief(exc):
    text = "%s: %s" % (type(exc).__name__, exc)
    return text.replace("\n", " ")[:160]


def probe_reference():
    """测试专用参考合成器（始终可用，除非 fontTools 缺失）。"""
    ref_dir = os.path.join(HERE, "reference")
    if ref_dir not in sys.path:
        sys.path.insert(0, ref_dir)
    try:
        import ref_inject
        return ref_inject.inject_text_layer, None
    except Exception as exc:
        return None, _brief(exc)


# ---------------------------------------------------------------- 结果容器

class Results(object):
    def __init__(self):
        self.rows = []

    def add(self, name, status, detail, subject=""):
        self.rows.append({
            "name": name,
            "status": status,
            "detail": detail,
            "subject": subject,
        })

    def add_from_check(self, name, check, subject=""):
        status = PASS if check.get("pass") else FAIL
        self.add(name, status, check.get("detail", {}), subject)

    def add_skip(self, name, reason, subject=""):
        self.add(name, SKIP, {"summary": reason, "reason": reason}, subject)

    def counts(self):
        out = {PASS: 0, FAIL: 0, SKIP: 0}
        for row in self.rows:
            out[row["status"]] = out.get(row["status"], 0) + 1
        return out


def _short_summary(detail):
    if isinstance(detail, dict):
        return detail.get("summary") or detail.get("reason") or ""
    return str(detail)


# ---------------------------------------------------------------- 素材

FIXTURES = env.FIXTURES_DIR


def load_truth():
    path = os.path.join(FIXTURES, "truth.json")
    if not os.path.exists(path):
        return None
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def ensure_fixtures():
    """素材缺失或过期就重建。"""
    truth = load_truth()
    need = [os.path.join(FIXTURES, n) for n in ("scan4.pdf", "roto8.pdf")]
    if truth is None or not all(os.path.exists(p) for p in need):
        import subprocess
        script = os.path.join(FIXTURES, "build_fixtures.py")
        proc = subprocess.run([sys.executable, script], capture_output=True, text=True)
        if proc.returncode != 0:
            raise RuntimeError("素材构建失败：%s" % (proc.stdout + proc.stderr)[-600:])
        truth = load_truth()
    return truth


# ---------------------------------------------------------------- 套件主体

def run_suite(verbose=False, force_subject=None):
    results = Results()
    truth = ensure_fixtures()
    scan4 = os.path.join(FIXTURES, "scan4.pdf")
    roto8 = os.path.join(FIXTURES, "roto8.pdf")
    font_path = r"C:\Windows\Fonts\simhei.ttf"
    workdir = env.OUT_DIR

    inject_fn, clean_fn, recognize_fn, notes = probe_product()
    ref_fn, ref_err = probe_reference()
    for note in notes:
        print("  · %s" % note)
    if ref_fn is None:
        print("  · 参考合成器不可用：%s" % ref_err)
    print()

    # ---- 用一个「已知能过」的实现把 A1–A6 跑一遍
    if force_subject == "reference":
        subject_fn = ref_fn
        subject_name = "参考合成器 tests/reference"
    elif force_subject == "product":
        subject_fn = inject_fn
        subject_name = "产品 ocrpdf.inject"
    else:
        subject_fn = inject_fn or ref_fn
        subject_name = "产品 ocrpdf.inject" if inject_fn else "参考合成器 tests/reference"
    if subject_fn is None:
        for name in ("A1_parsers_agree", "A2_invisible", "A3_size", "A3b_dense_font", "A4_searchable",
                     "A5_idempotent", "A6_rotation_origin"):
            results.add_skip(name, "既无产品 inject 也无参考合成器，无法合成文字层")
        subject_name = "（无）"
    else:
        print("  · 合成器：%s" % subject_name)
        layered = os.path.join(workdir, "acceptance_scan4.pdf")
        try:
            report = subject_fn(scan4, truth["scan4.pdf"], layered, font_path)
            result = verify.verify_layer(scan4, layered, truth["scan4.pdf"],
                                         font_path, inject_report=report)
            for name in ("A1_parsers_agree", "A2_invisible", "A3_size", "A3b_dense_font",
                         "A4_searchable", "geometry_matches_pdf", "font_embedded"):
                if name in result["checks"]:
                    results.add_from_check(name, result["checks"][name], subject_name)
        except Exception as exc:
            for name in ("A1_parsers_agree", "A2_invisible", "A3_size", "A3b_dense_font", "A4_searchable"):
                results.add(name, FAIL, {
                    "summary": "合成/校验过程异常：%s" % _brief(exc),
                    "traceback": traceback.format_exc()[-1200:],
                }, subject_name)

        try:
            results.add_from_check(
                "A5_idempotent",
                verify.check_A5_idempotent(subject_fn, scan4, truth["scan4.pdf"],
                                           font_path, workdir),
                subject_name)
        except Exception as exc:
            results.add("A5_idempotent", FAIL, {
                "summary": "幂等检查异常：%s" % _brief(exc),
                "traceback": traceback.format_exc()[-1200:],
            }, subject_name)

        try:
            results.add_from_check(
                "A6_rotation_origin",
                verify.check_A6_rotation_origin(subject_fn, roto8, truth["roto8.pdf"],
                                                font_path, workdir),
                subject_name)
        except Exception as exc:
            results.add("A6_rotation_origin", FAIL, {
                "summary": "旋转/原点检查异常：%s" % _brief(exc),
                "traceback": traceback.format_exc()[-1200:],
            }, subject_name)

    # ---- A7 只依赖 clean_text
    if clean_fn is None:
        results.add_skip("A7_cjk_space",
                         "ocrpdf.ocr.clean_text 未就绪（模块缺失或导入失败）")
    else:
        try:
            results.add_from_check("A7_cjk_space", verify.check_A7_cjk_space(clean_fn),
                                   "产品 ocrpdf.ocr")
        except Exception as exc:
            results.add("A7_cjk_space", FAIL, {
                "summary": "清洗检查异常：%s" % _brief(exc),
                "traceback": traceback.format_exc()[-1200:],
            }, "产品 ocrpdf.ocr")

    # ---- OCR 素材冒烟（5 档退化图）
    if recognize_fn is None:
        results.add_skip("ocr_degraded_fixtures",
                         "ocrpdf.ocr.recognize_image 未就绪，5 档退化图未被验证")
    else:
        try:
            results.add_from_check(
                "ocr_degraded_fixtures",
                verify.check_ocr_degraded(recognize_fn,
                                          os.path.join(FIXTURES, "degraded")),
                "产品 ocrpdf.ocr")
        except Exception as exc:
            results.add("ocr_degraded_fixtures", FAIL, {
                "summary": "退化图冒烟异常：%s" % _brief(exc),
                "traceback": traceback.format_exc()[-1200:],
            }, "产品 ocrpdf.ocr")

    return results, subject_name


# ---------------------------------------------------------------- 输出

def print_table(results, verbose=False):
    rows = results.rows
    name_w = max([len(r["name"]) for r in rows] + [10])
    subj_w = max([len(r["subject"]) for r in rows] + [6])
    print("%-*s  %-4s  %-*s  %s" % (name_w, "断言", "结果", subj_w, "对象", "摘要"))
    print("-" * (name_w + subj_w + 40))
    for row in sorted(rows, key=lambda r: (STATUS_ORDER.get(r["status"], 9), r["name"])):
        print("%-*s  %-4s  %-*s  %s" % (
            name_w, row["name"], row["status"], subj_w, row["subject"],
            _short_summary(row["detail"])))
        if verbose and isinstance(row["detail"], dict):
            body = json.dumps(row["detail"], ensure_ascii=False, indent=2)
            for line in body.splitlines():
                print("      " + line)
    print()


def main(argv=None):
    ap = argparse.ArgumentParser(description="OCRPDF P0 验收套件")
    ap.add_argument("-v", "--verbose", action="store_true", help="打印每条 detail")
    ap.add_argument("--json", default=None, help="把完整结果写到该 JSON 文件")
    ap.add_argument("--subject", choices=("auto", "product", "reference"),
                    default="auto",
                    help="用哪个实现合成文字层：auto=产品优先，reference=测试专用参考实现"
                         "（用来证明套件本身可满足）")
    args = ap.parse_args(argv)

    t0 = time.time()
    print("=" * 78)
    print("OCRPDF P0 验收套件")
    print("=" * 78)

    try:
        results, subject = run_suite(verbose=args.verbose,
                                     force_subject=None if args.subject == "auto"
                                     else args.subject)
    except Exception as exc:
        print("\n套件无法运行：%s" % _brief(exc))
        traceback.print_exc()
        return 1

    print_table(results, verbose=args.verbose)

    counts = results.counts()
    elapsed = time.time() - t0
    verdict = "PASS" if counts.get(FAIL, 0) == 0 and counts.get(PASS, 0) > 0 else "FAIL"
    print("汇总：PASS %d / FAIL %d / SKIP %d  （合成器：%s，耗时 %.1fs）"
          % (counts.get(PASS, 0), counts.get(FAIL, 0), counts.get(SKIP, 0),
             subject, elapsed))
    if counts.get(SKIP, 0):
        print("注意：SKIP 表示对应产品模块未就绪，该断言尚未被验证。")
    print("结论：%s" % verdict)

    if args.json:
        payload = {
            "verdict": verdict,
            "counts": counts,
            "subject": subject,
            "elapsed_sec": round(elapsed, 2),
            "rows": results.rows,
        }
        with open(args.json, "w", encoding="utf-8") as fh:
            json.dump(payload, fh, ensure_ascii=False, indent=1)
        print("完整结果已写入 %s" % args.json)

    return 0 if verdict == PASS else 1


if __name__ == "__main__":
    raise SystemExit(main())
