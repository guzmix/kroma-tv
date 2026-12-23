#!/usr/bin/env python3
"""Automated UI audit for KromaTV (Flutter).

Checks:
1. WCAG 2.1 contrast ratios for AppColors & MobileColors tokens.
2. Unbundled FontWeight usage (e.g. w800/w900 not in pubspec.yaml).
3. Opaque hardcoded Color(0xFF...) outside theme files.
4. Typography & border radius token drift summary.
5. Tabular figures & reduced-motion adoption.

Exits with code 1 if any P0 check fails (WCAG fail on primary/secondary/muted ink
against canvas/surface, or unbundled FontWeight).
"""

from __future__ import annotations

import collections
import glob
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_THEME = ROOT / "lib/core/theme/app_theme.dart"
MOBILE_THEME = ROOT / "lib/features/mobile/mobile_theme.dart"


def rel_lum(hex_rgb: str) -> float:
    r = int(hex_rgb[0:2], 16) / 255.0
    g = int(hex_rgb[2:4], 16) / 255.0
    b = int(hex_rgb[4:6], 16) / 255.0

    def ch(c: float) -> float:
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4

    return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)


def contrast_ratio(h1: str, h2: str) -> float:
    l1, l2 = rel_lum(h1), rel_lum(h2)
    hi, lo = max(l1, l2), min(l1, l2)
    return (hi + 0.05) / (lo + 0.05)


def extract_class_colors(path: Path, class_name: str) -> dict[str, str]:
    text = path.read_text(encoding="utf-8")
    m = re.search(rf"class\s+{class_name}\s*\{{(.*?)\n\}}", text, re.S)
    if not m:
        return {}
    body = m.group(1)
    colors: dict[str, str] = {}
    for name, argb in re.findall(
        r"static\s+const\s+Color\s+(\w+)\s*=\s*Color\(0x([0-9A-Fa-f]{8})\);", body
    ):
        if argb[:2].upper() == "FF":
            colors[name] = argb[2:].upper()
    return colors


def audit_contrast() -> tuple[list[str], list[str]]:
    p0_failures: list[str] = []
    warnings: list[str] = []

    app = extract_class_colors(APP_THEME, "AppColors")
    mobile = extract_class_colors(MOBILE_THEME, "MobileColors")
    # MobileColors aliases ink/accent/etc. from AppColors
    for alias in ("ink", "signalAmber", "onAirRed", "playingGreen"):
        if alias not in mobile and alias in app:
            mobile[alias] = app[alias]

    print("=== 1. WCAG Contrast Audit ===")
    checks = [
        (
            "AppColors",
            app,
            ["canvas", "surface", "surfaceElevated", "surfaceLift"],
            ["ink", "inkSecondary", "inkMuted", "signalAmber", "onAirRed", "playingGreen"],
        ),
        (
            "MobileColors",
            mobile,
            ["canvas", "surface", "surfaceRaised"],
            ["ink", "inkSecondary", "inkMuted"],
        ),
    ]

    for label, palette, bgs, fgs in checks:
        print(f"  [{label}]")
        for fg in fgs:
            if fg not in palette:
                continue
            row = []
            for bg in bgs:
                if bg not in palette:
                    continue
                ratio = contrast_ratio(palette[fg], palette[bg])
                tag = "PASS" if ratio >= 4.5 else ("AA-lg" if ratio >= 3.0 else "FAIL")
                row.append(f"{bg}:{ratio:.2f}({tag})")
                if fg in ("ink", "inkSecondary", "inkMuted") and bg in ("canvas", "surface"):
                    if ratio < 4.5:
                        p0_failures.append(
                            f"{label}.{fg} on {bg} is {ratio:.2f}:1 (< 4.5:1 WCAG AA)"
                        )
                elif fg == "inkMuted" and ratio < 3.5:
                    warnings.append(
                        f"{label}.{fg} on {bg} is {ratio:.2f}:1 (< 3.5:1)"
                    )
            print(f"    {fg:14s}: " + " | ".join(row))
    return p0_failures, warnings


def audit_files() -> tuple[list[str], list[str]]:
    p0_failures: list[str] = []
    warnings: list[str] = []

    ui_files = sorted(
        p
        for p in glob.glob(str(ROOT / "lib/**/*.dart"), recursive=True)
        if any(s in p for s in ("/features/", "/core/theme/", "/core/widgets/", "/main.dart"))
    )

    unbundled_weights: list[str] = []
    opaque_hardcoded: list[str] = []
    font_sizes: collections.Counter[str] = collections.Counter()
    radii: collections.Counter[str] = collections.Counter()
    tabular_files = 0
    reduced_motion_files = 0

    for file_str in ui_files:
        path = Path(file_str)
        rel = path.relative_to(ROOT).as_posix()
        is_theme = rel.endswith("theme.dart")
        text = path.read_text(encoding="utf-8")
        lines = text.splitlines()

        if "tabularFigures" in text:
            tabular_files += 1
        if "disableAnimations" in text:
            reduced_motion_files += 1

        for idx, line in enumerate(lines, 1):
            for w in re.findall(r"FontWeight\.(w[12389]00)", line):
                unbundled_weights.append(f"{rel}:{idx} uses FontWeight.{w}")
            if not is_theme:
                for c in re.findall(r"Color\(0xFF[0-9A-Fa-f]{6}\)", line):
                    opaque_hardcoded.append(f"{rel}:{idx} -> {c}")
            for fs in re.findall(r"fontSize:\s*([0-9.]+)", line):
                font_sizes[fs] += 1
            for r in re.findall(r"BorderRadius\.circular\(([0-9.]+)\)", line):
                radii[r] += 1

    print("\n=== 2. Typography, Tokens & Motion ===")
    print(f"  UI files scanned          : {len(ui_files)}")
    print(f"  Unbundled FontWeights     : {len(unbundled_weights)}")
    for item in unbundled_weights:
        print(f"    [P0] {item}")
        p0_failures.append(item)

    print(f"  Opaque Color(0xFF...)     : {len(opaque_hardcoded)} (outside theme files)")
    for item in opaque_hardcoded[:15]:
        print(f"    [P1] {item}")
    if len(opaque_hardcoded) > 15:
        print(f"    ... and {len(opaque_hardcoded) - 15} more")
    if opaque_hardcoded:
        warnings.append(f"{len(opaque_hardcoded)} opaque Color(0xFF...) outside theme files")

    print(f"  Distinct fontSize values  : {len(font_sizes)} (top 8: {font_sizes.most_common(8)})")
    print(f"  Distinct radii values     : {len(radii)} (top 8: {radii.most_common(8)})")
    print(f"  Files with tabularFigures : {tabular_files}")
    print(f"  Files with disableAnim    : {reduced_motion_files}")

    return p0_failures, warnings


def main() -> int:
    p0_a, warn_a = audit_contrast()
    p0_b, warn_b = audit_files()
    p0 = p0_a + p0_b
    warns = warn_a + warn_b

    print("\n=== Summary ===")
    print(f"  P0 failures : {len(p0)}")
    print(f"  Warnings    : {len(warns)}")
    if p0:
        for item in p0:
            print(f"  FAIL: {item}")
        return 1
    if warns:
        for item in warns:
            print(f"  FAIL: {item}")
        print("  FAIL: P1 UI warnings must be resolved.")
        return 1
    print("  OK: All P0 UI gates passed with zero P1 warnings.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
