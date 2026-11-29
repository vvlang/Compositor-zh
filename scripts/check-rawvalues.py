#!/usr/bin/env python3
"""检查每个用 localizedName 显示的枚举，它的 rawValue 是否都在目录里。

枚举的 rawValue 只有在源码里以字面量形式出现时，提取器才看得见。
`case sharpen = "Sharpen"` 里的 "Sharpen" 是 rawValue，不是界面文案，
提取器不会把它收进目录——所以这些键全靠 scripts/curated.json 手工补录。

漏补的后果是静默的：`L10n.name(rawValue)` 查不到键不会报错，只是原样返回
英文，界面上就是「锐化」变成了「Sharpen」。审计的其他检查都看不出这个，
所以这里单独查一遍。

用法:
    python3 scripts/check-rawvalues.py          # 有缺失就退出码 1
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Compositor" / "Localizable.xcstrings"

# enum Foo: String, CaseIterable { ... }
ENUM_DECL = re.compile(r"\benum\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([^{]*)\{")
# case a = "A", b = "B"  /  case a, b
CASE_LINE = re.compile(r"\bcase\s+([^:\n}]+)")
CASE_VALUE = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)\s*=\s*\"((?:[^\"\\]|\\.)*)\"")


def enum_bodies() -> dict[str, set[str]]:
    """每个枚举名 → 它的 rawValue 集合（只收 String raw 的枚举）。"""
    result: dict[str, set[str]] = {}
    for path in sorted((ROOT / "Compositor").rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        for match in ENUM_DECL.finditer(text):
            name, inherits = match.group(1), match.group(2)
            if "String" not in inherits:
                continue
            # 花括号配对，取出 enum 体
            depth, i = 0, match.end() - 1
            while i < len(text):
                if text[i] == "{":
                    depth += 1
                elif text[i] == "}":
                    depth -= 1
                    if depth == 0:
                        break
                i += 1
            body = text[match.end():i]
            values = result.setdefault(name, set())
            for case in CASE_LINE.finditer(body):
                segment = case.group(1)
                # 去掉 case 上方的属性（@available 之类）和尾部的 where
                for piece in segment.split(","):
                    piece = piece.strip()
                    if not piece or piece.startswith("@"):
                        continue
                    valued = CASE_VALUE.search(piece)
                    if valued:
                        values.add(valued.group(2))
                    elif re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", piece):
                        # String raw 的枚举，不写 = 时 rawValue 就是 case 名
                        values.add(piece)
    return result


def localized_types() -> set[str]:
    """声明了 localizedName 的类型名。"""
    names: set[str] = set()
    l10n = (ROOT / "Compositor" / "L10n.swift").read_text(encoding="utf-8")
    for match in re.finditer(r"extension\s+([A-Za-z_][A-Za-z0-9_.]*)\s*\{[^}]*var localizedName", l10n):
        names.add(match.group(1).split(".")[-1])
    # 私有枚举把 localizedName 写在 enum 体内（上游新增的设置页就是这样）。
    for path in sorted((ROOT / "Compositor").rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        for match in ENUM_DECL.finditer(text):
            depth, i = 0, match.end() - 1
            while i < len(text):
                if text[i] == "{":
                    depth += 1
                elif text[i] == "}":
                    depth -= 1
                    if depth == 0:
                        break
                i += 1
            if "var localizedName" in text[match.end():i]:
                names.add(match.group(1))
    return names


def main() -> int:
    if not CATALOG.exists():
        print(f"✗ {CATALOG.relative_to(ROOT)} 不存在")
        return 1
    keys = set(json.loads(CATALOG.read_text(encoding="utf-8"))["strings"])
    values = enum_bodies()
    missing: list[tuple[str, str]] = []

    for name in sorted(localized_types()):
        for value in sorted(values.get(name, set())):
            if value not in keys:
                missing.append((name, value))

    if missing:
        print("✗ 这些枚举的 rawValue 不在目录里，界面上会静默显示英文：")
        for name, value in missing:
            print(f"    {name}  \"{value}\"")
        print()
        print("  修法：把 rawValue 补进 scripts/curated.json（键）和 scripts/translations.json（译文），")
        print("  再跑 python3 scripts/gen-xcstrings.py。")
        return 1

    print(f"✓ {len(localized_types())} 个枚举的 rawValue 都在目录里")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
