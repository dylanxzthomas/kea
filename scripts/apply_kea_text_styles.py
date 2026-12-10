"""Move system text-style fonts to Kea's Geist token. Idempotent; run from the repository root.

`.font(.footnote)` becomes `.font(.kea(.footnote))` and `.font(.caption.weight(.semibold))` becomes
`.font(.kea(.caption, weight: .semibold))`; `.weight(expression)` and `.bold()` carry over. Other font expressions (sizes, display, mono, chained
modifiers) are left as written and counted, so a reviewer can see what still uses the system face.
Rerun after merging other branches to pick up new call sites.

Design: docs/design/operations.md
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
STYLES = "largeTitle|title2|title3|title|headline|subheadline|body|callout|footnote|caption2|caption"
# `.weight(...)` may hold any expression without parentheses, e.g. `.weight(isRead ? .medium : .semibold)`;
# `.bold()` is the same as `.weight(.bold)`.
PATTERN = re.compile(rf"\.font\(\.({STYLES})(?:\.weight\(([^()]+)\)|\.(bold)\(\))?\)")
REMAINING = re.compile(rf"\.font\(\.({STYLES})\b")


def convert(match: re.Match) -> str:
    style, weight, bold = match.group(1), match.group(2), match.group(3)
    if bold:
        weight = ".bold"
    return f".font(.kea(.{style}, weight: {weight.strip()}))" if weight else f".font(.kea(.{style}))"


def main() -> int:
    """Rewrite system text-style fonts in App/*.swift to Kea's token and list the ones left unchanged."""
    changed, total, remaining = 0, 0, []
    for path in sorted((ROOT / "App").glob("*.swift")):
        text = path.read_text()
        updated, count = PATTERN.subn(convert, text)
        if count:
            path.write_text(updated)
            changed += 1
            total += count
        for line_number, line in enumerate(updated.splitlines(), 1):
            if REMAINING.search(line):
                remaining.append(f"{path.relative_to(ROOT)}:{line_number}: {line.strip()[:110]}")
    print(f"Converted {total} call sites in {changed} files.")
    print(f"{len(remaining)} text-style fonts left as written (chained modifiers):")
    for line in remaining:
        print("  " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
