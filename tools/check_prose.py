#!/usr/bin/env python3
"""Check Typst monograph sections via `avoid-ai-writing/scripts/detect.js` and Typst paper rules.

Domain-agnostic linter for human-voiced Typst research monographs and textbooks.
Enforces:
1. `avoid-ai-writing` deterministic detector (`node .agents/skills/avoid-ai-writing/scripts/detect.js
   --context technical --source-mode rendered-markdown`) on extracted clean prose:
   zero `tier1Count`, zero `tier2Clusters`, zero `tier3Flags`, and zero pattern `issues`.
2. `avoid-ai-writing` formatting hygiene in Typst source:
   - Zero `#envelope-calc` web-UI callout cards (use display equations `$ ... $` or `table(...)`).
   - Zero `- *Bold.*` / `- *Bold:*` / `1. *Bold.*` list-label period/colon habits.
   - Zero `*bold*` phrase overuse in body prose (>1 bold span across body prose).
   - Zero prose em dashes (`—` or `---`) and zero curly quotes (`“ ” ‘ ’`) in `.typ` source.
3. Typst safety checks:
   - Zero LaTeX math syntax (`^{`, `_{`, `\\max`, `\\min`, `\\frac{`, `\\text{`).
   - Zero accidental Typst `~` non-breaking space before digits (`~75 ns` silently drops `~`).
   - Valid `#figure(` blocks (must include `caption:` and a visual/table primitive or `kind:`).
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

CURLY_QUOTE_RE = re.compile(r"[\u2018\u2019\u201c\u201d]")
LATEX_MATH_RE = re.compile(r"(\^\{|_\{|\\(?:max|min|frac|text|mathrm|textbf)\b)")
TILDE_NUM_RE = re.compile(r"(?<![A-Za-z0-9])~\d")
LIST_BOLD_LABEL_RE = re.compile(r"^\s*(?:[-+]|\d+\.)\s+\*[^*\n]+\*")
BOLD_SPAN_RE = re.compile(r"(?<![A-Za-z0-9\\])\*[^*\s][^*\n]*\*")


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
        out.append("\n" * fig_body.count("\n"))
        i = j
    return "".join(out), figures


def strip_comments_and_imports(src: str) -> str:
    """Blank out `//` comments, `#import(...)`, and fenced ```...``` blocks preserving line numbers."""
    lines = src.splitlines(keepends=True)
    cleaned: list[str] = []
    in_fence = False
    in_import_parens = 0
    for ln in lines:
        stripped = ln.lstrip()
        if stripped.startswith("```"):
            in_fence = not in_fence
            cleaned.append("\n" if ln.endswith("\n") else "")
            continue
        if in_import_parens > 0:
            in_import_parens += ln.count("(") - ln.count(")")
            cleaned.append("\n" if ln.endswith("\n") else "")
            continue
        if stripped.startswith("#import "):
            delta = ln.count("(") - ln.count(")")
            if delta > 0:
                in_import_parens = delta
            cleaned.append("\n" if ln.endswith("\n") else "")
            continue
        if in_fence or stripped.startswith("//"):
            cleaned.append("\n" if ln.endswith("\n") else "")
            continue
        ln_no_comment = re.sub(r"(?<!:)//.*$", "", ln)
        cleaned.append(ln_no_comment)
    return "".join(cleaned)


def typst_prose_to_markdown(prose_src: str) -> str:
    """Convert stripped Typst prose (including `#footnote[...]`) into clean Markdown for `detect.js`."""
    text = prose_src
    footnotes: list[str] = []

    while "#footnote[" in text:
        p = text.index("#footnote[")
        depth = 0
        k = p + len("#footnote")
        closed = False
        while k < len(text):
            if text[k] == "[":
                depth += 1
            elif text[k] == "]":
                depth -= 1
                if depth == 0:
                    footnotes.append(text[p + len("#footnote[") : k].strip())
                    text = text[:p] + text[k + 1 :]
                    closed = True
                    break
            k += 1
        if not closed:
            break

    # Convert Typst headings `= Title` -> `# Title`
    text = re.sub(r"^(={1,4})\s+", lambda m: "#" * len(m.group(1)) + " ", text, flags=re.M)
    # Strip standalone display-math lines `$ ... $` so math variables don't skew prose tokens
    text = re.sub(r"^\s*\$.*\$\s*$", "", text, flags=re.M)
    # Simplify inline math `$x$` -> `x`
    text = re.sub(r"\$([^$\n]+)\$", r"\1", text)
    # Replace `@label` cross-refs and remaining `#cmd` directives safely so `#` is never read as a hashtag
    text = re.sub(r"@[A-Za-z0-9_-]+", "Figure 1", text)
    text = re.sub(r"#[A-Za-z0-9_-]+", "", text)

    if footnotes:
        clean_fns = [re.sub(r"\$([^$\n]+)\$", r"\1", fn) for fn in footnotes]
        text = text.rstrip() + "\n\n" + "\n\n".join(clean_fns) + "\n"
    return text


def find_detect_script() -> Path | None:
    repo_root = Path(__file__).resolve().parent.parent
    candidate = repo_root / ".agents" / "skills" / "avoid-ai-writing" / "scripts" / "detect.js"
    return candidate if candidate.is_file() else None


def run_avoid_ai_detector(path: Path, markdown_text: str) -> list[str]:
    script = find_detect_script()
    if script is None:
        return [f"{path}: missing `.agents/skills/avoid-ai-writing/scripts/detect.js`"]

    with tempfile.NamedTemporaryFile("w", suffix=".md", encoding="utf-8", delete=False) as tf:
        tf.write(markdown_text)
        tmp_path = Path(tf.name)

    try:
        res = subprocess.run(
            [
                "node",
                str(script),
                "--file",
                str(tmp_path),
                "--context",
                "technical",
                "--source-mode",
                "rendered-markdown",
            ],
            capture_output=True,
            text=True,
        )
    finally:
        tmp_path.unlink(missing_ok=True)

    if res.returncode != 0:
        return [f"{path}: `avoid-ai-writing/scripts/detect.js` exited {res.returncode}: {res.stderr.strip()}"]

    data = json.loads(res.stdout)
    stats = data.get("stats", {})
    issues = data.get("issues", [])
    errs: list[str] = []

    for iss in issues:
        itype = iss.get("type", "pattern")
        itext = iss.get("text", "")
        isev = iss.get("severity", "medium")
        isug = iss.get("suggestion")
        hint = f" (suggestion: {isug})" if isug else ""
        errs.append(f"{path}: avoid-ai-writing `{itype}` [{isev}]: \"{itext}\"{hint}")

    if stats.get("tier1Count", 0) > 0 and not any("tier1" in e for e in errs):
        errs.append(f"{path}: avoid-ai-writing `tier1Count={stats['tier1Count']}` (>0)")
    if stats.get("tier2Clusters", 0) > 0 and not any("tier2" in e for e in errs):
        errs.append(f"{path}: avoid-ai-writing `tier2Clusters={stats['tier2Clusters']}` (>0)")
    if stats.get("tier3Flags", 0) > 0 and not any("tier3" in e for e in errs):
        errs.append(f"{path}: avoid-ai-writing `tier3Flags={stats['tier3Flags']}` (>0)")

    return errs


def check_file(path: Path, min_words: int | None, max_words: int | None) -> tuple[list[str], dict[str, int]]:
    errors: list[str] = []
    if not path.is_file():
        return [f"{path}: file does not exist"], {}

    raw_src = path.read_text(encoding="utf-8")
    no_figs_src, figures = extract_figures(raw_src)
    prose_src = strip_comments_and_imports(no_figs_src)
    prose_lines = prose_src.splitlines()

    # 1. Curly quotes across full source
    for lineno, line in enumerate(raw_src.splitlines(), start=1):
        m = CURLY_QUOTE_RE.search(line)
        if m:
            errors.append(f"{path}:{lineno}: curly quote '{m.group(0)}' found; use straight ASCII quotes")

    # 2. Disallow web-UI `#envelope-calc` callouts, em dashes, LaTeX math braces, and `~75` NBSP traps
    bold_spans = 0
    for lineno, line in enumerate(prose_lines, start=1):
        if "#envelope-calc" in line:
            errors.append(
                f"{path}:{lineno}: `#envelope-calc` callout box found; use centered display math `$ ... $` "
                f"or a thin-ruled `table(...)` in research-paper format"
            )
        if "\u2014" in line or "---" in line:
            errors.append(f"{path}:{lineno}: em dash found in prose; use commas, periods, or `#footnote[...]`")
        for m in LATEX_MATH_RE.finditer(line):
            errors.append(
                f"{path}:{lineno}: LaTeX math syntax '{m.group(0)}' in Typst source; "
                f"use Typst math (`^(...)`, `_(...)`, `max(...)`, `a / b`)"
            )
        for m in TILDE_NUM_RE.finditer(line):
            errors.append(
                f"{path}:{lineno}: Typst `~` before digit ('{m.group(0)}') renders as a non-breaking space; "
                f"write `roughly N` or `$approx N$`"
            )
        if LIST_BOLD_LABEL_RE.match(line):
            errors.append(
                f"{path}:{lineno}: bold list-label opener violates `avoid-ai-writing` (Bold overuse / List-label periods); "
                f"use `===` subsections, flowing prose, or plain unbolded list items"
            )
        # Count bold `*...*` spans outside math `$...$`
        line_no_math = re.sub(r"\$[^$]*\$", "", line)
        bold_spans += len(BOLD_SPAN_RE.findall(line_no_math))

    if bold_spans > 1:
        errors.append(
            f"{path}: {bold_spans} `*bold*` spans in body prose (>1); strip bold emphasis per `avoid-ai-writing` "
            f"(use `===` headings or `_italics_` on first term definition)"
        )

    # 3. Validate `#figure(` blocks
    for start_line, fig in figures:
        if "caption:" not in fig:
            errors.append(f"{path}:{start_line}: `#figure(` block is missing `caption:`")
        has_graphic = any(
            tok in fig for tok in ("block(", "grid(", "box(", "image(", "table(", "stack(", "canvas(", "mp-block(")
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
                f"{path}:{start_line}: `#figure(` contains no recognized visual/table primitive or explicit `kind:`"
            )

    # 4. Run `avoid-ai-writing` deterministic Node detector on rendered Markdown extract
    md_extract = typst_prose_to_markdown(prose_src)
    errors.extend(run_avoid_ai_detector(path, md_extract))

    prose_words = len(md_extract.split())
    if min_words is not None and prose_words < min_words:
        errors.append(f"{path}: prose word count {prose_words} is below `--min-words {min_words}`")
    if max_words is not None and prose_words > max_words:
        errors.append(f"{path}: prose word count {prose_words} exceeds `--max-words {max_words}`")

    stats = {
        "prose_words": prose_words,
        "figures_and_tables": len(figures),
        "footnotes": raw_src.count("#footnote["),
        "display_equations": len(re.findall(r"^\s*\$.*\$\s*$", prose_src, flags=re.M)),
    }
    return errors, stats


def main() -> int:
    parser = argparse.ArgumentParser(description="Check Typst sections via avoid-ai-writing and paper layout rules.")
    parser.add_argument("files", nargs="+", help="One or more .typ section files to check")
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
                f"  - {path}: {stats['prose_words']} prose words, "
                f"{stats['figures_and_tables']} figure/table(s), "
                f"{stats['display_equations']} display equation(s), "
                f"{stats['footnotes']} footnote(s)"
            )

    if all_errors:
        print(f"PROSE CHECK FAILED ({len(all_errors)} issue(s)):", file=sys.stderr)
        for err in all_errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print(
        f"OK: {len(args.files)} section file(s) passed `avoid-ai-writing` (`detect.js --context technical`) "
        f"and Typst research-paper checks (0 issues):"
    )
    for s in summaries:
        print(s)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
