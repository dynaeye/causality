#!/usr/bin/env python3
"""Report Chinese string literals that are hardcoded in Swift instead of living
in the localization table, plus locale parity and doc-quoted labels.

    python3 scripts/localization-report.py                     # report
    python3 scripts/localization-report.py --write-baseline f  # save baseline
    python3 scripts/localization-report.py --baseline f         # compare

The baseline is JSON: {"literals": {"<literal>": ["file:line", ...]}, ...}
Compare mode prints what got moved into the table, what is still hardcoded, and
what is newly hardcoded since the baseline was taken.
"""

from __future__ import annotations

import argparse
import json
import pathlib
import re
import sys
from collections import defaultdict

ROOT = pathlib.Path(__file__).resolve().parent.parent

APP_SWIFT = ROOT / "Sources" / "Causality"
CORE_SWIFT = ROOT / "Packages" / "CausalityCore" / "Sources" / "CausalityCore"
CLI_SWIFT = ROOT / "Packages" / "CausalityCore" / "Sources" / "CausalCLI"
APP_TABLE = APP_SWIFT / "zh-Hans.lproj" / "Localizable.strings"
CORE_TABLE = CORE_SWIFT / "Resources" / "zh-Hans.lproj" / "Localizable.strings"

APP_LOCALES = ["zh-Hans", "en", "ja", "zh-Hant"]
CORE_LOCALES = ["zh-Hans", "en", "ja", "zh-Hant"]

DOCS = [
    ROOT / "README.zh-Hans.md",
    ROOT / "docs" / "cli.zh-Hans.md",
    ROOT / "docs" / "mcp.zh-Hans.md",
]

# Files whose hardcoded strings belong to the MCP settings work.
MCP_FILES = {"CLISettingsView.swift", "CLITool.swift"}

# Literals that are supposed to stay Chinese.
INTENTIONAL = {
    "因",  # brand wordmark
    "果",
    "简体中文",  # language names are listed in their own script
    "日本語",
    "繁體中文",
    "節點與時機",  # storyboard header the CLI matches to detect zh-Hant
    "脉络",  # headings the Markdown importer accepts
    "弧线",
    "参考",
    "角色",
    "场所",
    "事实",
    "世界观",
}

CJK = re.compile(r"[\u3000-\u303f\u4e00-\u9fff\uff00-\uffef]")
LITERAL = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
KEY_LINE = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=', re.MULTILINE)
INTERP = "\\" + "("
PLACEHOLDER = re.compile(
    r"%(?:[0-9]+\$)?(?:lld|llu|ld|d|u|f|@|s|@\*|1\$@)|" + re.escape(INTERP) + r"[^)]*\)"
)


def normalize(text: str) -> str:
    """Reduce every placeholder to one token, so a Swift literal that
    interpolates a value matches a table key that spells out %lld."""
    return PLACEHOLDER.sub("#", text)


def table_keys(path: pathlib.Path) -> set[str]:
    if not path.exists():
        return set()
    return set(KEY_LINE.findall(path.read_text(encoding="utf-8")))


def category(rel_path: str) -> str:
    name = rel_path.split("/")[-1]
    if rel_path.startswith("Packages/"):
        if "/Fixtures/" in rel_path:
            return "core-fixtures"
        if "/AI/" in rel_path:
            return "core-ai"
        if "/CausalCLI/" in rel_path:
            return "cli"
        return "core-model"
    if name == "BrandWordmark.swift":
        return "app-brand"
    return "app-ui"


def swift_files() -> list[pathlib.Path]:
    files = []
    for root in (APP_SWIFT, CORE_SWIFT, CLI_SWIFT):
        files.extend(p for p in root.rglob("*.swift") if ".lproj" not in p.parts)
    return sorted(files)


def hardcoded(keys: set[str]) -> dict[str, list[str]]:
    found: dict[str, list[str]] = defaultdict(list)
    norm_keys = {normalize(k) for k in keys}
    for path in swift_files():
        rel = path.relative_to(ROOT).as_posix()
        for lineno, line in enumerate(
            path.read_text(encoding="utf-8").splitlines(), 1
        ):
            if line.lstrip().startswith("//"):
                continue
            for raw in LITERAL.findall(line):
                lit = raw
                if not lit.strip() or not CJK.search(lit) or normalize(lit) in norm_keys:
                    continue
                found[lit].append(f"{rel}:{lineno}")
    return dict(found)


def locale_parity() -> list[str]:
    problems = []
    for base, locales in (
        (APP_SWIFT, APP_LOCALES),
        (CORE_SWIFT / "Resources", CORE_LOCALES),
    ):
        tables = {
            loc: table_keys(base / f"{loc}.lproj" / "Localizable.strings")
            for loc in locales
        }
        reference = tables["zh-Hans"]
        for loc, keys in tables.items():
            missing = reference - keys
            extra = keys - reference
            if missing:
                sample = ", ".join(sorted(missing)[:5])
                problems.append(
                    f"{loc}: {len(missing)} key(s) missing vs zh-Hans ({sample})"
                )
            if extra:
                sample = ", ".join(sorted(extra)[:5])
                problems.append(
                    f"{loc}: {len(extra)} extra key(s) not in zh-Hans ({sample})"
                )
    return problems


def doc_labels(keys: set[str], hard: dict[str, list[str]]) -> list[tuple[str, str]]:
    rows = []
    for doc in DOCS:
        if not doc.exists():
            continue
        text = doc.read_text(encoding="utf-8")
        for label in sorted(set(re.findall(r"「([^「」\n]{1,40})」", text))):
            if label in keys or label not in hard:
                continue
            rows.append((doc.relative_to(ROOT).as_posix(), label))
    return rows


def report(hard: dict[str, list[str]]) -> None:
    buckets: dict[str, list[str]] = defaultdict(list)
    for lit, places in hard.items():
        buckets[category(places[0])].append(lit)

    print(f"hardcoded Chinese literals outside the table: {len(hard)}\n")
    for name in sorted(buckets):
        print(f"  {name:14} {len(buckets[name])}")

    mcp = [
        lit
        for lit, places in hard.items()
        if any(p.split(":")[0].split("/")[-1] in MCP_FILES for p in places)
    ]
    print(f"\nMCP scope (CLISettingsView / CLITool): {len(mcp)}")
    print(
        "intentional (brand wordmark, language names): "
        f"{len([lit for lit in hard if lit in INTENTIONAL])}"
    )

    problems = locale_parity()
    print(f"\nlocale key parity: {'OK' if not problems else 'PROBLEMS'}")
    for problem in problems:
        print(f"  ! {problem}")

    rows = doc_labels(
        table_keys(APP_TABLE) | table_keys(CORE_TABLE), hard
    )
    print(f"\ndoc-quoted labels that are still hardcoded: {len(rows)}")
    for doc, label in rows:
        print(f"  {doc}: 「{label}」")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--baseline", help="baseline JSON to compare against")
    ap.add_argument("--write-baseline", help="write the current state to this JSON")
    args = ap.parse_args()

    app_keys = table_keys(APP_TABLE) | table_keys(CORE_TABLE)
    hard = hardcoded(app_keys)

    if args.write_baseline:
        out = {
            "literals": {k: sorted(set(v)) for k, v in sorted(hard.items())}
        }
        pathlib.Path(args.write_baseline).write_text(
            json.dumps(out, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )
        print(f"baseline written: {args.write_baseline} ({len(hard)} literals)")
        return 0

    if args.baseline:
        baseline_path = pathlib.Path(args.baseline)
        try:
            base = json.loads(baseline_path.read_text(encoding="utf-8"))["literals"]
        except (OSError, ValueError, KeyError) as exc:
            print(f"cannot read baseline {baseline_path}: {exc}", file=sys.stderr)
            return 1
        fixed = sorted(set(base) - set(hard))
        still = sorted(set(base) & set(hard))
        new = sorted(set(hard) - set(base))
        print(f"baseline: {len(base)} literals")
        print(f"\nmoved into the table since the baseline: {len(fixed)}")
        for lit in fixed:
            print(f"  ✓ {lit}")
        print(f"\nstill hardcoded: {len(still)}")
        for lit in still:
            print(f"  · {lit}   <- {', '.join(hard[lit][:3])}")
        print(f"\nnewly hardcoded: {len(new)}")
        for lit in new:
            print(f"  + {lit}   <- {', '.join(hard[lit][:3])}")
        return 0

    report(hard)
    return 0


if __name__ == "__main__":
    sys.exit(main())
