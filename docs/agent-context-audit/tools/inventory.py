#!/usr/bin/env python3
"""Inventory agent-facing text in this repository.

Byte counts are measured from the files. Token counts are an explicit
heuristic, not a tokenizer measurement:

    estimated_tokens = ceil(non_CJK_utf8_bytes / 4) + CJK_codepoints

CJK covers Han, kana, and Hangul. The heuristic is documented in
docs/agent-context-audit/INVENTORY.md and must not be reported as an actual
token count.

Usage: python3 docs/agent-context-audit/tools/inventory.py [repo-root]
Outputs: docs/agent-context-audit/inventory.csv and a size summary on stdout.
"""

from __future__ import annotations

import csv
import math
import pathlib
import re
import sys

AUDIT_DIR = "docs/agent-context-audit"
ROOT_INSTRUCTION = "AGENTS.md"
RULE_DIR = ".agents/rules"
SKILL_DIR = ".agents/skills"
PR_TEMPLATE = ".github/pull_request_template.md"
STRUCTURED_CONFIG = ["skills-lock.json", ".dev-profile.example.json", "release.json"]

CJK_RANGES = (
    (0x3400, 0x4DBF),
    (0x4E00, 0x9FFF),
    (0xF900, 0xFAFF),
    (0x3040, 0x30FF),
    (0xAC00, 0xD7AF),
)

BACKTICK = re.compile(r"`([^`]+)`")
MARKDOWN_LINK = re.compile(r"\]\(([^)]+)\)")


def is_cjk(ch: str) -> bool:
    code = ord(ch)
    return any(lo <= code <= hi for lo, hi in CJK_RANGES)


def estimate_tokens(data: bytes) -> int:
    text = data.decode("utf-8", errors="replace")
    cjk_bytes = 0
    cjk_chars = 0
    for ch in text:
        if is_cjk(ch):
            cjk_chars += 1
            cjk_bytes += len(ch.encode("utf-8"))
    non_cjk_bytes = len(data) - cjk_bytes
    return math.ceil(non_cjk_bytes / 4) + cjk_chars


def read_text(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def references(text: str) -> set[str]:
    found: set[str] = set()
    for raw in BACKTICK.findall(text):
        token = raw.strip()
        if token.startswith(("docs/", "scripts/", "Sources/", "Tests/", "Support/", ".agents/", ".github/")):
            found.add(token.rstrip(".,;:"))
    for raw in MARKDOWN_LINK.findall(text):
        token = raw.strip()
        if not token.startswith(("http://", "https://", "mailto:", "#")):
            found.add(token.rstrip(".,;:"))
    return found


def main() -> int:
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    audit = root / AUDIT_DIR
    instruction_files = [root / ROOT_INSTRUCTION]
    instruction_files += sorted((root / RULE_DIR).glob("*.md"))
    instruction_files += sorted((root / PR_TEMPLATE).parent.glob("pull_request_template.md"))

    referenced: set[str] = set()
    referenced_by: dict[str, set[str]] = {}
    for path in instruction_files:
        if not path.is_file():
            continue
        rel = path.relative_to(root).as_posix()
        for ref in references(read_text(path)):
            referenced.add(ref)
            referenced_by.setdefault(ref, set()).add(rel)

    rows: list[dict[str, object]] = []

    def add(path: pathlib.Path, file_type: str, auto: bool, triggered: bool, usage: str) -> None:
        rel = path.relative_to(root).as_posix()
        data = path.read_bytes()
        refs = sorted(
            source
            for target, sources in referenced_by.items()
            if rel == target or rel.startswith(target.rstrip("/") + "/")
            for source in sources
        )
        rows.append(
            {
                "path": rel,
                "type": file_type,
                "bytes": len(data),
                "est_tokens": estimate_tokens(data),
                "auto_loaded": "yes" if auto else "no",
                "triggered": "yes" if triggered else "no",
                "referenced_by": ";".join(sorted(set(refs))),
                "action": usage,
            }
        )

    if (root / ROOT_INSTRUCTION).is_file():
        add(root / ROOT_INSTRUCTION, "AGENTS", True, False, "keep")
    for path in sorted((root / RULE_DIR).glob("*.md")):
        add(path, "Rule", False, True, "keep")
    for path in sorted((root / SKILL_DIR).rglob("*.md")):
        add(path, "Skill", False, True, "keep")
    if (root / PR_TEMPLATE).is_file():
        add(root / PR_TEMPLATE, "PRTemplate", False, True, "keep")

    # Referenced docs (explicit path in an instruction file), then other docs.
    # Files already inventoried as skills/rules are not counted twice.
    seen: set[str] = {str(row["path"]) for row in rows}
    for ref in sorted(referenced):
        candidate = root / ref
        if candidate.is_file() and candidate.suffix == ".md":
            rel = candidate.relative_to(root).as_posix()
            if rel not in seen and not rel.startswith(AUDIT_DIR):
                add(candidate, "ReferencedDoc", False, True, "keep")
                seen.add(rel)
    for path in sorted((root / "docs").rglob("*.md")):
        rel = path.relative_to(root).as_posix()
        if rel not in seen and not rel.startswith(AUDIT_DIR):
            add(path, "ProjectDoc", False, False, "retain-not-injected")
            seen.add(rel)
    for path in sorted(root.glob("README*.md")):
        add(path, "Readme", False, False, "retain-not-injected")
    for name in STRUCTURED_CONFIG:
        path = root / name
        if path.is_file():
            add(path, "StructuredConfig", False, True, "keep")

    out = audit / "inventory.csv"
    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(
            handle,
            fieldnames=["path", "type", "bytes", "est_tokens", "auto_loaded", "triggered", "referenced_by", "action"],
        )
        writer.writeheader()
        writer.writerows(rows)

    totals: dict[str, list[int]] = {}
    for row in rows:
        bucket = totals.setdefault(str(row["type"]), [0, 0, 0])
        bucket[0] += 1
        bucket[1] += int(row["bytes"])
        bucket[2] += int(row["est_tokens"])
    for kind, (count, size, tokens) in sorted(totals.items()):
        print(f"{kind:16} files={count:4d} bytes={size:8d} est_tokens={tokens:7d}")
    injected = sum(int(r["est_tokens"]) for r in rows if r["auto_loaded"] == "yes")
    triggered = sum(int(r["est_tokens"]) for r in rows if r["triggered"] == "yes")
    print(f"auto-loaded est_tokens={injected}")
    print(f"triggered est_tokens={triggered}")
    print(f"wrote {out.relative_to(root)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
