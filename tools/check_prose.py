#!/usr/bin/env python3
"""Check Typst textbook chapters for $unslop hygiene, Typst math/figure traps, and bullet walls.

Domain-agnostic prose linter for human-voiced Typst monographs and textbooks.
Enforces:
- Zero `$unslop` AI vocabulary clichés and filler phrases.
- Zero em dashes (`—` or `---`) in prose (use periods, commas, or `#footnote[...]`).
- Zero curly quotes (`“ ” ‘ ’`) in `.typ` source (use straight ASCII quotes).
- Zero LaTeX math braces/commands (`^{`, `_{`, `\\max`, `\\min`, `\\frac{`, `\\text{`) in Typst.
- Valid `#figure(` blocks (must include `caption:` and must not wrap bare `raw` without `kind:`,
  which Typst misrenders as "Listing").
- Flowing prose over `- *Bold:*` inline-header lists or oversized bold-lead-in bullet walls,
  without applying robotic Simplified Technical English sentence-length choppers.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

BANNED_WORDS = [
    "additionally",
    "bedrock",
    "crucial",
    "delve",
    "delves",
    "delving",
    "enduring",
    "enhance",
    "enhances",
    "enhancing",
    "facilitate",
    "facilitates",
    "flywheel",
    "fostering",
    "garner",
    "interplay",
    "intricate",
    "leverage",
    "leverages",
    "leveraging",
    "modality",
    "nexus",
    "numerous",
    "paradigm",
    "pivotal",
    "scaffolding",
    "showcase",
    "showcases",
    "showcasing",
    "substrate",
    "tapestry",
    "testament",
    "underscore",
    "underscores",
    "underscoring",
    "utilize",
    "utilizes",
    "utilizing",
    "vibrant",
]

BANNED_PHRASES = [
    "boasts",
    "due to the fact that",
    "in order to",
    "it is important to note",
    "it is worth noting that",
    "north star",
    "serves as",
    "stands as",
]

BANNED_WORD_RE = re.compile(r"\b(" + "|".join(re.escape(w) for w in BANNED_WORDS) + r")\b", re.I)
BANNED_PHRASE_RE = re.compile(r"\b(" + "|".join(re.escape(p) for p in BANNED_PHRASES) + r")\b", re.I)
CURLY_QUOTE_RE = re.compile(r"[\u2018\u2019\u201c\u201d]")
LATEX_MATH_RE = re.compile(r"(\^\{|_\{|\\(?:max|min|frac|text|mathrm|textbf)\b)")
INLINE_COLON_BULLET_RE = re.compile(r"^\s*[-+]\s+\*[^*\n]+:\*", re.M)
BOLD_BULLET_LINE_RE = re.compile(r"^\s*(?:[-+]|\d+\.)\s+\*[^*\n]+\*(.*)$")


def extract_figures(src: str) -> tuple[str, list[tuple[int, str]]]:
    """Return `(prose_without_figures, [(start_line, figure_block_text), ...])`."""
    figures: list[tuple[int, str]] = []
    out: list[str] = []
    i = 0
    n = len(src)
    needle = "#figure("
    while i < n:
        pos = src.find(needle, i)
        if pos == -1:
            out.append(src[i:])
            break
        out.append(src[i:pos])
        start_line = src.count("\n", 0, pos) + 1
        depth = 0
        j = pos + len("#figure")
        while j < n:
            ch = src[j]
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                if depth == 0:
                    j += 1
                    break
            j += 1
        fig_body = src[pos:j]
        figures.append((start_line, fig_body))
        # Preserve line numbers in `out` by emitting matching newlines
        out.append("\n" * fig_body.count("\n"))
        i = j
    return "".join(out), figures


def strip_comments_and_raw_blocks(src: str) -> str:
    """Blank out `//` comments and fenced ```...``` raw blocks while preserving line numbers."""
    lines = src.splitlines(keepends=True)
    cleaned: list[str] = []
    in_fence = False
    for ln in lines:
        stripped = ln.lstrip()
        if stripped.startswith("```"):
            in_fence = not in_fence
            cleaned.append("\n" if ln.endswith("\n") else "")
            continue
        if in_fence or stripped.startswith("//") or stripped.startswith("#import "):
            cleaned.append("\n" if ln.endswith("\n") else "")
            continue
        # Remove trailing `// ...` comments outside URLs (`https://`)
        ln_no_comment = re.sub(r"(?<!:)//.*$", "", ln)
        cleaned.append(ln_no_comment)
    return "".join(cleaned)


def check_file(path: Path, min_words: int | None, max_words: int | None) -> tuple[list[str], dict[str, int]]:
    errors: list[str] = []
    if not path.is_file():
        return [f"{path}: file does not exist"], {}

    raw_src = path.read_text(encoding="utf-8")
    no_figs_src, figures = extract_figures(raw_src)
    prose_src = strip_comments_and_raw_blocks(no_figs_src)
    prose_lines = prose_src.splitlines()

    # 1. Check curly quotes across full source
    for lineno, line in enumerate(raw_src.splitlines(), start=1):
        m = CURLY_QUOTE_RE.search(line)
        if m:
            errors.append(f"{path}:{lineno}: curly quote '{m.group(0)}' found; use straight ASCII quotes")

    # 2. Check prose lines for em dashes, banned AI words/phrases, and LaTeX math syntax
    for lineno, line in enumerate(prose_lines, start=1):
        if "\u2014" in line or "---" in line:
            errors.append(
                f"{path}:{lineno}: em dash found in prose; use commas, periods, or `#footnote[...]` instead"
            )
        for m in BANNED_WORD_RE.finditer(line):
            errors.append(f"{path}:{lineno}: banned `$unslop` vocabulary '{m.group(0)}'")
        for m in BANNED_PHRASE_RE.finditer(line):
            errors.append(f"{path}:{lineno}: banned `$unslop` phrase '{m.group(0)}'")
        for m in LATEX_MATH_RE.finditer(line):
            errors.append(
                f"{path}:{lineno}: LaTeX math syntax '{m.group(0)}' in Typst source; "
                f"use Typst math (`^ (...)`, `_ (...)`, `max(...)`, `a / b`)"
            )

    # 3. Check `#figure(...)` blocks for caption and graphic/kind safety
    for start_line, fig in figures:
        if "caption:" not in fig:
            errors.append(f"{path}:{start_line}: `#figure(` block is missing `caption:`")
        has_graphic = any(
            tok in fig for tok in ("block(", "grid(", "box(", "image(", "table(", "stack(", "canvas(")
        )
        has_raw = "```" in fig or "raw(" in fig
        has_kind = "kind:" in fig
        if has_raw and not has_kind and not has_graphic:
            errors.append(
                f"{path}:{start_line}: `#figure(` wraps raw text without `kind: image` or vector primitives "
                f"(Typst will mislabel it as 'Listing')"
            )
        if not has_graphic and not has_kind:
            errors.append(
                f"{path}:{start_line}: `#figure(` contains no recognized visual primitive (`block`, `grid`, "
                f"`box`, `image`, `table`) or explicit `kind:`"
            )

    # 4. Check inline-header colon bullets and bold-bullet wall fatigue
    for m in INLINE_COLON_BULLET_RE.finditer(prose_src):
        lineno = prose_src.count("\n", 0, m.start()) + 1
        errors.append(
            f"{path}:{lineno}: inline-header colon bullet (`{m.group(0).strip()}`) violates `$unslop` Rule 16; "
            f"use prose paragraphs or a period lead-in (`- *Lead-in.* Detail...`) for short takeaways"
        )

    prose_words = len(prose_src.split())
    bold_bullet_words = 0
    oversized_bullets: list[tuple[int, int]] = []
    for lineno, line in enumerate(prose_lines, start=1):
        bm = BOLD_BULLET_LINE_RE.match(line)
        if bm:
            bw = len(line.split())
            bold_bullet_words += bw
            if bw > 115:
                oversized_bullets.append((lineno, bw))

    for lineno, bw in oversized_bullets:
        errors.append(
            f"{path}:{lineno}: single bold-lead-in list item is {bw} words (>115); "
            f"convert multi-sentence explanations into flowing prose paragraphs"
        )

    if prose_words >= 800 and (bold_bullet_words / max(prose_words, 1)) > 0.26:
        pct = 100.0 * bold_bullet_words / prose_words
        errors.append(
            f"{path}: bold-lead-in bullets account for {pct:.1f}% of prose ({bold_bullet_words}/{prose_words} words, >26%); "
            f"write explanations as continuous prose and reserve bold-lead-in lists for concise takeaways"
        )

    if min_words is not None and prose_words < min_words:
        errors.append(f"{path}: prose word count {prose_words} is below `--min-words {min_words}`")
    if max_words is not None and prose_words > max_words:
        errors.append(f"{path}: prose word count {prose_words} exceeds `--max-words {max_words}`")

    stats = {
        "prose_words": prose_words,
        "figures": len(figures),
        "footnotes": raw_src.count("#footnote["),
        "envelope_calcs": raw_src.count("#envelope-calc("),
    }
    return errors, stats


def main() -> int:
    parser = argparse.ArgumentParser(description="Check Typst chapter files for $unslop and monograph craft.")
    parser.add_argument("files", nargs="+", help="One or more .typ chapter files to check")
    parser.add_argument("--min-words", type=int, default=None, help="Optional minimum prose word count")
    parser.add_argument("--max-words", type=int, default=None, help="Optional maximum prose word count")
    args = parser.parse_args()

    all_errors: list[str] = []
    summaries: list[str] = []

    for f in args.files:
        path = Path(f)
        errs, stats = check_file(path, args.min_words, args.max_words)
        all_errors.extend(errs)
        if stats:
            summaries.append(
                f"  - {path}: {stats['prose_words']} prose words, {stats['figures']} figure(s), "
                f"{stats['envelope_calcs']} envelope-calc(s), {stats['footnotes']} footnote(s)"
            )

    if all_errors:
        print(f"PROSE CHECK FAILED ({len(all_errors)} issue(s)):", file=sys.stderr)
        for err in all_errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print(f"OK: {len(args.files)} chapter file(s) passed `$unslop` and Typst monograph checks (0 issues):")
    for s in summaries:
        print(s)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
