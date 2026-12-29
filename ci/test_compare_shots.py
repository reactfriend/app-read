#!/usr/bin/env python3
"""`ci/compare_shots.py` 的自检：不依赖 CI、不依赖模拟器。

四个用例对应 T4 的验收口径：
1. 同一张图 → 通过（无假阳性）；
2. 正文整体下移 1px（模拟「行距改 1pt」）→ 失败；
3. 只改状态栏（时间 / 电量）→ 通过（顶部被裁掉）；
4. 尺寸不同 / 缺图 → 失败并单独报告，不冒充像素回归。

跑法：`python3 ci/test_compare_shots.py`
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
COMPARE = os.path.join(HERE, "compare_shots.py")


def make(path: str, shift: int = 0, status_fill: int = 200) -> None:
    image = Image.new("L", (200, 400), 255)
    draw = ImageDraw.Draw(image)
    draw.rectangle((0, 0, 200, 40), fill=status_fill)   # 状态栏：默认裁掉
    for y in range(60, 380, 20):
        draw.line((10, y + shift, 190, y + shift), fill=0)
    image.save(path)


def run(current: str, golden: str, report: str) -> tuple[int, str]:
    result = subprocess.run(
        [sys.executable, COMPARE, "--current", current, "--golden", golden, "--report", report],
        capture_output=True, text=True, check=False,
    )
    return result.returncode, result.stdout


def main() -> int:
    failures: list[str] = []
    with tempfile.TemporaryDirectory() as root:
        golden = os.path.join(root, "golden")
        current = os.path.join(root, "current")
        report = os.path.join(root, "report")
        for path in (golden, current, report):
            os.makedirs(path)
        make(os.path.join(golden, "page.png"))

        # 1 相同
        make(os.path.join(current, "page.png"))
        code, _ = run(current, golden, report)
        if code != 0:
            failures.append("相同截图应通过")

        # 2 正文下移 1px
        make(os.path.join(current, "page.png"), shift=1)
        code, out = run(current, golden, report)
        if code == 0:
            failures.append("正文位移 1px 应失败")
        if "regression" not in out:
            failures.append("正文位移应报 regression")

        # 3 只改状态栏
        make(os.path.join(current, "page.png"), status_fill=20)
        code, out = run(current, golden, report)
        if code != 0:
            failures.append("状态栏差异应被裁掉")
        if "ok" not in out:
            failures.append("状态栏差异应报 ok")

        # 4 尺寸不同
        Image.new("L", (220, 400), 255).save(os.path.join(current, "page.png"))
        code, out = run(current, golden, report)
        if code == 0 or "size_mismatch" not in out:
            failures.append("尺寸不同应单独报 size_mismatch")

        # 5 缺图
        os.remove(os.path.join(current, "page.png"))
        code, out = run(current, golden, report)
        if code == 0 or "missing" not in out:
            failures.append("缺图应失败并报 missing")

        # 6 没有基准：跳过而不是失败
        empty_golden = os.path.join(root, "empty")
        os.makedirs(empty_golden)
        code, out = run(current, empty_golden, report)
        if code != 0 or "跳过" not in out:
            failures.append("没有基准时应跳过")

        # 7 基准名与本次名只差「_0_UUID」后缀：按归一 key 对齐，仍能比上
        make(os.path.join(current, "page.png"))
        make(
            os.path.join(current, "page_0_05263DB7-2312-4379-B8B8-23C4A06E9791.png")
        )
        os.remove(os.path.join(current, "page.png"))
        code, out = run(current, golden, report)
        if code != 0 or "ok" not in out:
            failures.append("带 UUID 后缀的截图应按归一名字对齐（期望 ok）")

        report_path = os.path.join(report, "report.json")
        if os.path.exists(report_path):
            with open(report_path, encoding="utf-8") as handle:
                json.load(handle)

    if failures:
        print("[T4 自检] 失败：")
        for item in failures:
            print(" -", item)
        return 1
    print("[T4 自检] 7 个用例全部符合预期")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
