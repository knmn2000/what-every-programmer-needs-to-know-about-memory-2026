#!/usr/bin/env python3
"""Check Typst monograph sections via `avoid-ai-writing/scripts/detect.js`, abbreviation allowlists, and paper rules.

Domain-agnostic linter for human-voiced Typst research monographs and textbooks.
Enforces:
1. `avoid-ai-writing` deterministic detector (`node .agents/skills/avoid-ai-writing/scripts/detect.js
   --context technical --source-mode rendered-markdown`) on extracted clean prose:
   zero `tier1Count`, zero `tier2Clusters`, zero `tier3Flags`, and zero pattern `issues`.
2. Formatting & hygiene in Typst source:
   - Zero `#envelope-calc` web-UI callout cards (use display equations `$ ... $` or `table(...)`).
   - Zero `- *Bold.*` / `- *Bold:*` / `1. *Bold.*` list-label period/colon habits.
   - Zero `*bold*` phrase overuse in body prose (>1 bold span across body prose).
   - Zero prose em dashes (`—` or `---`) and zero curly quotes (`“ ” ‘ ’`) in `.typ` source.
3. Typst safety checks:
   - Zero LaTeX math syntax (`^{`, `_{`, `\\max`, `\\min`, `\\frac{`, `\\text{`).
   - Zero accidental Typst `~` non-breaking space before digits (`~75 ns` silently drops `~`).
   - Valid `#figure(` blocks (must include `caption:` and a visual/table primitive or `kind:`).
4. Optional abbreviation allowlist (`book/abbreviations.txt` or `--abbreviations`):
   - Flags uppercase/mixed-case abbreviations in body prose and figure text not on the allowlist.
5. Optional word-count ceilings (`--max-words` or `--check-budgets` against `book/outline.yaml`).
6. Advisory editorial prompts (non-blocking signals for human/agent review):
   - Runs of uniform paragraph length, oversized (>115-word) paragraphs, repeated reassurance
     templates, unsupported coverage percentages, high footnote ratios, and low-frequency (<5)
     abbreviations.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path

CURLY_QUOTE_RE = re.compile(r"[\u2018\u2019\u201c\u201d]")
LATEX_MATH_RE = re.compile(r"(\^\{|_\{|\\(?:max|min|frac|text|mathrm|textbf)\b)")
TILDE_NUM_RE = re.compile(r"(?<![A-Za-z0-9])~\d")
LIST_BOLD_LABEL_RE = re.compile(r"^\s*(?:[-+]|\d+\.)\s+\*[^*\n]+\*")
BOLD_SPAN_RE = re.compile(r"(?<![A-Za-z0-9\\])\*[^*\s][^*\n]*\*")

# Matches abbreviations/acronyms like DRAM, VIPT, STLB, PML4, MSHR, L1d, x86-64, ARM64, RISC-V, I/O, NVMe, PCIe, SoC, uOp, tRCD
ABBREV_RE = re.compile(
    r"(?<![A-Za-z0-9/`])("
    r"x86-64|x86|ARM64|RISC-V|I/O|NVMe|PCIe|SoC|uOp|AoS|SoA|L1d|L1i|L[123]|C11"
    r"|t[A-Z]{2,4}"
    r"|[A-Z]{2,}[0-9A-Za-z-]*"
    r")(?![A-Za-z0-9/])"
)

# Short non-abbreviation uppercase tokens to ignore (Roman numerals, single letters, units, common words)
IGNORED_UPPER_TOKENS = {
    "II", "III", "IV", "VI", "VII", "VIII", "IX", "XI", "XII",
    "OK", "ID", "US", "UK", "EU", "UN", "AM", "PM",
    "KiB", "MiB", "GiB", "TiB", "PiB", "KB", "MB", "GB", "TB", "GHz", "MHz", "kHz", "Hz",
    "MT", "GT", "MB/s", "GB/s", "TB/s", "PCI", "PC",
}

REASSURANCE_PATTERNS = [
    (re.compile(r"\b(?:you do not need to memorize|do not worry if|can safely forget|matters far less for software)\b", re.I),
     "reassurance-template opener"),
    (re.compile(r"\b(?:more than ninety percent|ninety-five percent|overwhelming majority|most non-trivial)\b", re.I),
     "unsupported coverage/frequency claim"),
]


def load_allowlist(path: Path | None) -> set[str] | None:
    if path is None or not path.is_file():
        return None
    allowed: set[str] = set()
    for line in path.read_text(encoding="utf-8").splitlines():
        tok = line.strip()
        if not tok or tok.startswith("#"):
            continue
        allowed.add(tok)
    return allowed


def load_outline_targets(repo_root: Path) -> dict[str, int]:
    outline_path = repo_root / "book" / "outline.yaml"
    if not outline_path.is_file():
        return {}
    targets: dict[str, int] = {}
    current_file: str | None = None
    for line in outline_path.read_text(encoding="utf-8").splitlines():
        m_file = re.match(r'\s*file:\s*"([^"]+)"', line)
        if m_file:
            current_file = Path(m_file.group(1)).name
        m_tw = re.match(r"\s*target_words:\s*(\d+)", line)
        if m_tw and current_file:
            targets[current_file] = int(m_tw.group(1))
    return targets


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


def typst_prose_to_markdown(prose_src: str) -> tuple[str, list[str]]:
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

    text = re.sub(r"^(={1,4})\s+", lambda m: "#" * len(m.group(1)) + " ", text, flags=re.M)
    text = re.sub(r"^\s*\$.*\$\s*$", "", text, flags=re.M)
    text = re.sub(r"\$([^$\n]+)\$", r"\1", text)
    text = re.sub(r"@[A-Za-z0-9_-]+", "Figure 1", text)
    text = re.sub(r"#[A-Za-z0-9_-]+", "", text)

    clean_fns = [
        re.sub(r"#[A-Za-z0-9_-]+", "", re.sub(r"@[A-Za-z0-9_-]+", "Figure 1", re.sub(r"\$([^$\n]+)\$", r"\1", fn)))
        for fn in footnotes
    ]
    if clean_fns:
        text = text.rstrip() + "\n\n" + "\n\n".join(clean_fns) + "\n"
    return text, clean_fns


def extract_figure_text(fig: str) -> str:
    """Extract bracketed visible text strings `[...]` from a Typst `#figure(...)` block."""
    # Remove Typst string arguments like `font: "DejaVu Sans Mono"` and hex color literals
    cleaned = re.sub(r'font:\s*"[^"]*"', "", fig)
    cleaned = re.sub(r'rgb\("[^"]*"\)', "", cleaned)
    parts = re.findall(r"\[([^\[\]\n]{1,120})\]", cleaned)
    return " ".join(parts)


def is_allowed_abbrev(raw_tok: str, allowlist: set[str]) -> str | None:
    """Return canonical allowlist key if `raw_tok` is permitted, else None."""
    tok = raw_tok.strip("-_")
    if not tok:
        return ""
    if tok in IGNORED_UPPER_TOKENS:
        return ""
    if tok in allowlist:
        return tok
    # Plural of uppercase acronym: CPUs -> CPU, GPUs -> GPU, TLBs -> TLB
    if tok.endswith("s") and len(tok) >= 3 and tok[:-1] in (allowlist | IGNORED_UPPER_TOKENS):
        return tok[:-1] if tok[:-1] in allowlist else ""
    # Hyphenated compound of allowed tokens or allowed token + plain lowercase/numeric modifier (e.g., CPU-GPU, NUMA-aware, DDR5-6400)
    if "-" in tok:
        parts = tok.split("-")
        matched_keys: list[str] = []
        for p in parts:
            if not p or p.islower() or p.isdigit():
                continue
            k = is_allowed_abbrev(p, allowlist)
            if k is None:
                return None
            if k:
                matched_keys.append(k)
        return matched_keys[0] if matched_keys else ""
    return None


def scan_abbreviations(prose_src: str, figures: list[tuple[int, str]], allowlist: set[str]) -> tuple[list[str], Counter[str]]:
    """Return `(disallowed_messages, counts_of_allowed_abbrevs)`."""
    counts: Counter[str] = Counter()
    disallowed: dict[str, list[int]] = {}

    def scan_text(text: str, lineno: int) -> None:
        cleaned = re.sub(r"`[^`\n]+`", " ", text)
        cleaned = re.sub(r"https?://\S+", " ", cleaned)
        cleaned = re.sub(r"\b0x[0-9A-Fa-f]+\b", " ", cleaned)
        cleaned = re.sub(r"\$[^$\n]+\$", " ", cleaned)
        for m in ABBREV_RE.finditer(cleaned):
            raw_tok = m.group(1)
            key = is_allowed_abbrev(raw_tok, allowlist)
            if key is None:
                disallowed.setdefault(raw_tok, []).append(lineno)
            elif key:
                counts[key] += 1

    for lineno, line in enumerate(prose_src.splitlines(), start=1):
        scan_text(line, lineno)
    for start_line, fig in figures:
        scan_text(extract_figure_text(fig), start_line)

    msgs: list[str] = []
    for tok, lines in sorted(disallowed.items()):
        sample = ", ".join(str(x) for x in lines[:4])
        more = f" (+{len(lines) - 4} more)" if len(lines) > 4 else ""
        msgs.append(f"disallowed abbreviation '{tok}' at line(s) {sample}{more}; spell out or add to allowlist")
    return msgs, counts


def collect_advisories(
    path: Path,
    prose_src: str,
    footnotes: list[str],
    prose_words: int,
    abbrev_counts: Counter[str],
) -> list[str]:
    """Return non-blocking editorial review prompts for structural AI smells."""
    advisories: list[str] = []
    lines = prose_src.splitlines()

    # Check reassurance templates & unsupported coverage claims
    for lineno, line in enumerate(lines, start=1):
        for rx, label in REASSURANCE_PATTERNS:
            if rx.search(line):
                advisories.append(f"{path}:{lineno}: advisory [{label}]")

    # Check body paragraphs: oversized (>115 words) and uniform runs (4+ consecutive within ±20 words)
    para_sizes: list[tuple[int, int]] = []
    cur_start: int | None = None
    cur_buf: list[str] = []
    for lineno, raw_ln in enumerate(lines, start=1):
        s = raw_ln.strip()
        if not s or s.startswith("=") or s.startswith("$") or s.startswith("-") or re.match(r"^\d+\.\s", s):
            if cur_buf and cur_start is not None:
                wc = len(" ".join(cur_buf).split())
                if wc >= 15:
                    para_sizes.append((cur_start, wc))
                cur_buf = []
                cur_start = None
            continue
        if cur_start is None:
            cur_start = lineno
        cur_buf.append(s)
    if cur_buf and cur_start is not None:
        wc = len(" ".join(cur_buf).split())
        if wc >= 15:
            para_sizes.append((cur_start, wc))

    for start_ln, wc in para_sizes:
        if wc > 115:
            advisories.append(f"{path}:{start_ln}: advisory [long paragraph: {wc} words (>115); consider splitting]")

    # Uniform cadence run: 4+ consecutive paragraphs with max-min <= 20 words and mean >= 65 words
    for idx in range(max(0, len(para_sizes) - 3)):
        window = para_sizes[idx : idx + 4]
        wcs = [w for _, w in window]
        if max(wcs) - min(wcs) <= 20 and sum(wcs) / 4 >= 65:
            advisories.append(
                f"{path}:{window[0][0]}: advisory [uniform paragraph run: {wcs} words across 4 consecutive paragraphs]"
            )
            break

    # Footnote word share
    fn_words = sum(len(fn.split()) for fn in footnotes)
    if prose_words > 0 and fn_words / prose_words > 0.10:
        pct = 100.0 * fn_words / prose_words
        advisories.append(f"{path}: advisory [footnote word share is {pct:.1f}% ({fn_words} words, >10%)]")

    # Sentence fragment right after display math
    prev_was_display = False
    for lineno, raw_ln in enumerate(lines, start=1):
        s = raw_ln.strip()
        if not s:
            continue
        if prev_was_display and re.match(r"^[a-z]", s):
            advisories.append(f"{path}:{lineno}: advisory [lowercase continuation after display equation]")
        prev_was_display = s.startswith("$") and s.endswith("$") and len(s) > 2

    # Low-frequency (<5) allowlisted abbreviations (excluding units/standard short tokens)
    unit_like = {"KiB", "MiB", "GiB", "TiB", "KB", "MB", "GB", "TB", "GHz", "MHz", "GB/s", "TB/s", "FLOP/s", "GT/s", "MIT", "CC", "BY", "SA", "URL", "POSIX", "C11"}
    low_freq = [f"{k}({v})" for k, v in sorted(abbrev_counts.items()) if v < 5 and k not in unit_like]
    if low_freq:
        advisories.append(f"{path}: advisory [allowlisted abbreviations used <5 times: {', '.join(low_freq)}]")

    return advisories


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


def check_file(
    path: Path,
    min_words: int | None,
    max_words: int | None,
    allowlist: set[str] | None,
    enforce_abbrevs: bool,
) -> tuple[list[str], list[str], dict[str, int]]:
    errors: list[str] = []
    advisories: list[str] = []
    if not path.is_file():
        return [f"{path}: file does not exist"], [], {}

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
        line_no_math = re.sub(r"`[^`\n]*`", "", re.sub(r"\$[^$]*\$", "", line))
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
    md_extract, footnotes = typst_prose_to_markdown(prose_src)
    errors.extend(run_avoid_ai_detector(path, md_extract))

    # 5. Abbreviation allowlist check
    abbrev_counts: Counter[str] = Counter()
    if allowlist is not None:
        abbrev_msgs, abbrev_counts = scan_abbreviations(prose_src, figures, allowlist)
        if enforce_abbrevs:
            errors.extend(f"{path}: {m}" for m in abbrev_msgs)
        else:
            advisories.extend(f"{path}: advisory [{m}]" for m in abbrev_msgs)

    prose_words = len(md_extract.split())
    if min_words is not None and prose_words < min_words:
        errors.append(f"{path}: prose word count {prose_words} is below `--min-words {min_words}`")
    if max_words is not None and prose_words > max_words:
        errors.append(f"{path}: prose word count {prose_words} exceeds `--max-words {max_words}`")

    # 6. Non-blocking editorial advisories
    advisories.extend(collect_advisories(path, prose_src, footnotes, prose_words, abbrev_counts))

    stats = {
        "prose_words": prose_words,
        "figures_and_tables": len(figures),
        "footnotes": raw_src.count("#footnote["),
        "display_equations": len(re.findall(r"^\s*\$.*\$\s*$", prose_src, flags=re.M)),
    }
    return errors, advisories, stats


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Check Typst sections via avoid-ai-writing, abbreviation allowlist, and paper layout rules."
    )
    parser.add_argument("files", nargs="+", help="One or more .typ section files to check")
    parser.add_argument("--min-words", type=int, default=None, help="Optional minimum prose word count")
    parser.add_argument("--max-words", type=int, default=None, help="Optional maximum prose word count")
    parser.add_argument(
        "--check-budgets",
        action="store_true",
        help="Enforce each section's `target_words` ceiling from `book/outline.yaml` (+5% grace)",
    )
    parser.add_argument(
        "--abbreviations",
        type=Path,
        default=None,
        help="Path to abbreviation allowlist file (defaults to `book/abbreviations.txt` if present)",
    )
    parser.add_argument(
        "--strict-abbreviations",
        action="store_true",
        help="Fail (exit 1) on any abbreviation not in the allowlist (otherwise reported as advisory)",
    )
    parser.add_argument(
        "--no-advisory",
        action="store_true",
        help="Suppress non-blocking editorial advisories",
    )
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    allowlist_path = args.abbreviations or (repo_root / "book" / "abbreviations.txt")
    allowlist = load_allowlist(allowlist_path)
    outline_targets = load_outline_targets(repo_root) if args.check_budgets else {}

    all_errors: list[str] = []
    all_advisories: list[str] = []
    summaries: list[str] = []

    for f in args.files:
        path = Path(f)
        eff_max = args.max_words
        if eff_max is None and args.check_budgets and path.name in outline_targets:
            eff_max = int(outline_targets[path.name] * 1.05)
        errs, advs, stats = check_file(
            path,
            args.min_words,
            eff_max,
            allowlist,
            args.strict_abbreviations,
        )
        all_errors.extend(errs)
        all_advisories.extend(advs)
        if stats:
            budget_note = f" / ceiling {eff_max}" if eff_max is not None else ""
            summaries.append(
                f"  - {path}: {stats['prose_words']} prose words{budget_note}, "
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
        f"OK: {len(args.files)} section file(s) passed mechanical `avoid-ai-writing` (`detect.js --context technical`) "
        f"and Typst checks (0 errors). Paragraph purpose, technical scope, and cross-section repetition still require editorial review:"
    )
    for s in summaries:
        print(s)
    if all_advisories and not args.no_advisory:
        print(f"\nEDITORIAL ADVISORIES ({len(all_advisories)} review prompt(s)):")
        for adv in all_advisories:
            print(f"  - {adv}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
