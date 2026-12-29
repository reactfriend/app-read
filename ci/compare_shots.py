#!/usr/bin/env python3
"""截图逐像素回归（docs/技术选型与竞品对照.md T4）。

把 CI 产出的模拟器截图与 `ci/golden/` 里的基准图做灰度比对，输出「差异像素占比」，
超过阈值就失败并给出差异图——排版类改动（行距、页边距、笔迹偏移、工具条项数）
从此有自动判据，不用再靠人眼翻截图。

用法：
    python3 ci/compare_shots.py --current shots --golden ci/golden --report shots/diff \
        --threshold 0.002

约定：
- 只比 `ci/golden/` 里出现的文件名；基准目录为空 = 还没建基准，直接跳过（退出 0）。
- 忽略顶部状态栏（时间 / 电量 / 信号）：默认裁掉上面 12%。
- 尺寸不一致不算像素差异，单独报 `size_mismatch`（换机型 / 换模拟器时基准要重做）。
- 灰度差 ≤ 8 视为同一像素，压掉抗锯齿抖动带来的假阳性。

依赖：Pillow（CI 里 `pip install pillow`）。
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from dataclasses import dataclass, asdict

try:
    from PIL import Image, ImageChops
except ImportError:  # pragma: no cover - CI 缺依赖时给出明确提示
    print("缺少 Pillow：请先 pip install pillow", file=sys.stderr)
    raise SystemExit(2)

DEFAULTS = {
    "threshold": 0.002,   # 0.2% 像素
    "top_crop": 0.12,     # 顶部状态栏
    "tolerance": 8,       # 灰度容差
}

# xcresult 导出的附件名会带「_序号_UUID」后缀，每次运行都不一样：
# 03h-文本阅读器_0_05263DB7-2312-4379-B8B8-23C4A06E9791.png
# 基准图不可能跟着每次变，所以比对按去掉后缀的名字对齐。
_UUID_SUFFIX = re.compile(
    r"_\d+_[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"
)


def shot_key(filename: str) -> str:
    """把截图文件名归一成稳定的 key（去掉扩展名与随机后缀）。"""
    stem = filename[:-4] if filename.lower().endswith(".png") else filename
    return _UUID_SUFFIX.sub("", stem)


@dataclass
class ShotResult:
    name: str
    status: str            # ok / regression / size_mismatch / missing
    diff_ratio: float = 0.0
    golden_size: str = ""
    current_size: str = ""


def crop_top(image: Image.Image, top_crop: float) -> Image.Image:
    if top_crop <= 0:
        return image
    height = image.height
    top = int(height * min(max(top_crop, 0.0), 0.9))
    return image.crop((0, top, image.width, height))


def compare_one(name: str, golden_path: str, current_path: str,
                top_crop: float, tolerance: int) -> tuple[ShotResult, Image.Image | None]:
    golden = Image.open(golden_path).convert("L")
    current = Image.open(current_path).convert("L")

    if golden.size != current.size:
        return ShotResult(
            name=name,
            status="size_mismatch",
            golden_size=f"{golden.width}x{golden.height}",
            current_size=f"{current.width}x{current.height}",
        ), None

    golden = crop_top(golden, top_crop)
    current = crop_top(current, top_crop)
    if golden.width == 0 or golden.height == 0:
        return ShotResult(name=name, status="size_mismatch"), None

    diff = ImageChops.difference(golden, current)
    # 灰度差 ≤ tolerance 视为同一像素：抗锯齿 / 字体微调不该算回归
    different = sum(1 for value in diff.getdata() if value > tolerance)
    total = golden.width * golden.height
    ratio = different / total if total else 1.0

    # 差异图：在基准的灰度底上用红色标出超过容差的像素，便于人眼看是哪儿变了
    marked = Image.open(golden_path).convert("RGB")
    offset = int(marked.height * min(max(top_crop, 0.0), 0.9))
    marked_pixels = marked.load()
    diff_pixels = diff.load()
    for y in range(diff.height):
        row_offset = y
        for x in range(diff.width):
            if diff_pixels[x, row_offset] > tolerance:
                marked_pixels[x, y + offset] = (255, 0, 0)

    status = "regression" if ratio > DEFAULTS["threshold"] else "ok"
    return ShotResult(name=name, status=status, diff_ratio=round(ratio, 6)), marked


def main() -> int:
    parser = argparse.ArgumentParser(description="截图逐像素回归")
    parser.add_argument("--current", required=True, help="本次 CI 截图目录")
    parser.add_argument("--golden", required=True, help="基准图目录（ci/golden）")
    parser.add_argument("--report", required=True, help="差异图与 report.json 输出目录")
    parser.add_argument("--threshold", type=float, default=DEFAULTS["threshold"])
    parser.add_argument("--top-crop", type=float, default=DEFAULTS["top_crop"])
    parser.add_argument("--tolerance", type=int, default=DEFAULTS["tolerance"])
    args = parser.parse_args()

    DEFAULTS["threshold"] = args.threshold

    goldens = sorted(
        name for name in os.listdir(args.golden)
        if name.lower().endswith(".png")
    ) if os.path.isdir(args.golden) else []

    if not goldens:
        print(f"[T4] {args.golden} 里还没有基准图，跳过像素比对（把稳定版截图提交进去即可启用）")
        return 0

    os.makedirs(args.report, exist_ok=True)
    results: list[ShotResult] = []

    # 本次截图按归一 key 建索引：基准图叫「03h-文本阅读器.png」，
    # 本次可能是「03h-文本阅读器_0_<UUID>.png」，两边都对得上。
    current_by_key: dict[str, str] = {}
    if os.path.isdir(args.current):
        for candidate in sorted(os.listdir(args.current)):
            if not candidate.lower().endswith(".png"):
                continue
            current_by_key.setdefault(shot_key(candidate), os.path.join(args.current, candidate))

    for name in goldens:
        golden_path = os.path.join(args.golden, name)
        current_path = current_by_key.get(shot_key(name))
        if not current_path or not os.path.exists(current_path):
            results.append(ShotResult(name=name, status="missing"))
            print(f"[T4] {name}: missing（缺截图）")
            continue

        result, marked = compare_one(name, golden_path, current_path, args.top_crop, args.tolerance)
        results.append(result)
        if marked is not None:
            marked.save(os.path.join(args.report, f"diff-{name}"))
        print(f"[T4] {name}: {result.status} 差异 {result.diff_ratio:.3%}")

    with open(os.path.join(args.report, "report.json"), "w", encoding="utf-8") as handle:
        json.dump([asdict(item) for item in results], handle, ensure_ascii=False, indent=2)

    failures = [item for item in results if item.status in {"regression", "size_mismatch", "missing"}]
    print(f"[T4] 共 {len(results)} 张，失败 {len(failures)} 张，阈值 {args.threshold:.3%}")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
