#!/usr/bin/env python3
"""Deterministic prose and cadence linter for monograph sections in Typst (.typ) or LaTeX (.tex).

Rules that fail the run:
  chatter        stock conversational filler ("buckle up", "let's dive", "crucially", ...)
  exclamation    `!` in prose
  em-dash        two em dashes (or spaced en dashes) within 700 words, about one page
  list-wall      more than 5 list items in a row, or a section that is more than 40% list
  figure-scale   \\resizebox, scale=, or scale(...) in a figure
  leaked-path    an internal authoring path such as book/sources/*.yaml in reader-facing text
  code-width     a line over 46 characters in a code block
  monotony       a paragraph of 4 or more sentences whose sentence lengths have a population
                 standard deviation under 4.5 words
  detector       avoid-ai-writing findings, only with --with-detect

Rule that warns, and fails with --strict-ungrounded:
  ungrounded     a speedup or percentage claim in a paragraph with no figure, table, section,
                 citation, or link

Typst files are read with the scanner in check_figure.py. Code blocks, math, figures, tables, comments, and
labels are removed before the prose rules run. Figure captions and footnotes are checked as separate units.

Teaching signposts such as "Suppose we" and "Notice what happens" are always allowed.

check_prose.py still owns abbreviations, word budgets, and Typst syntax traps.
"""

from __future__ import annotations

import argparse
import json
import re
import statistics
import sys
from collections import Counter
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path

from check_figure import Node, Scanner, figure_nodes, without
from check_prose import run_avoid_ai_detector

PAGE_WORDS = 700
MAX_LIST_RUN = 5
MAX_LIST_SHARE = 0.40
CODE_COLUMNS = 46
MIN_SENTENCES = 4
MIN_STDDEV = 4.5

CHATTER = [
    r"\bbuckle up\b",
    r"\bhere'?s the kicker\b",
    r"\bspoiler alert\b",
    r"\blet'?s (?:dive|unpack|delve)\b",
    r"\bit(?:'s| is) not just .+?, it(?:'s| is)\b",
    r"\bin today's (?:modern|fast-paced)\b",
    r"\bcrucially\b",
    r"\bgame-?changer\b",
    r"\bat the end of the day\b",
]
CHATTER_RE = re.compile("|".join(f"(?:{p})" for p in CHATTER), re.I)

SIGNPOST_RE = re.compile(
    r"\b(?:suppose (?:we|you|that)|notice (?:what happens|how|that)|at this point one might ask"
    r"|we return to this in section|consider (?:what|how|a|an|the)|recall (?:that|from))\b",
    re.I,
)

LEAK_RE = re.compile(r"(?:\bbook/(?:sources|state|build)/|(?<![\w/])state/|\.agents/)[\w./*<>-]*")
FIGURE_SCALE_RE = re.compile(r"\\(?:resizebox|scalebox)\b|(?<![\w-])scale(?:\s*=|\()")

CLAIM_RE = re.compile(
    r"\b\d[\d,.]*\s*(?:x|\u00d7|times|percent|%|-?fold)\s+(?:as\s+)?"
    r"(?:faster|slower|quicker|higher|lower|more|less|fewer|better|improvement|speed-?up|throughput|reduction)\b"
    r"|\b(?:speed-?up|slowdown|improvement|reduction) of (?:about |roughly |up to )?\d"
    r"|\b(?:twice|half|(?:two|three|four|five|ten) times) as (?:fast|slow|quick)"
    r"|\b\d[\d,.]*\s*-?fold\b",
    re.I,
)
GROUNDED_RE = re.compile(r"\bREF\b|\bLINK\b|\b(?:Figure|Table|Section|Listing|Appendix|Equation)\s*\d", re.I)

ABBREVIATIONS = r"\b(?:e\.g|i\.e|vs|cf|et al|etc|approx|Fig|Figs|Eq|Sec|No|Dr|Mr|Ms|St|Inc)\."


# ---------------------------------------------------------------------------
# Document model: both formats parse to the same units, so each rule is written once.
# ---------------------------------------------------------------------------


@dataclass
class Unit:
    """One run of prose with inline code, math, and references reduced to single tokens."""

    kind: str  # "para", "item", "heading", "caption", or "footnote"
    text: str
    lines: list[tuple[int, int]]  # (character offset, source line), ascending
    level: int = 0  # heading depth, 1 is the section title

    def line_at(self, offset: int) -> int:
        return max((pair for pair in self.lines if pair[0] <= offset), default=self.lines[0])[1]

    @property
    def line(self) -> int:
        return self.lines[0][1]

    @property
    def words(self) -> int:
        return count_words(self.text)


@dataclass
class Doc:
    path: Path
    units: list[Unit]
    code: list[tuple[int, str]]  # (source line, text) for every line inside a code block
    figures: list[tuple[int, str]]  # (first source line, source)
    visible: str  # source without comments and imports, line numbers kept

    @property
    def markdown(self) -> str:
        prefix = {"heading": lambda u: "#" * u.level + " ", "item": lambda u: "- "}
        return "\n\n".join(prefix.get(u.kind, lambda u: "")(u) + u.text for u in self.units) + "\n"


@dataclass(frozen=True)
class Finding:
    rule: str
    line: int
    message: str
    warning: bool = False


def count_words(text: str) -> int:
    return sum(1 for tok in text.split() if any(c.isalnum() for c in tok))


def blank(text: str) -> str:
    return "\n" * text.count("\n")


def balanced_end(src: str, start: int) -> int:
    """Index just past the bracket that closes the one at `start`."""
    pairs = {"(": ")", "[": "]", "{": "}"}
    opener, closer = src[start], pairs[src[start]]
    depth = 0
    for i in range(start, len(src)):
        if src[i] == "\\":
            continue
        if src[i] == opener and (i == 0 or src[i - 1] != "\\"):
            depth += 1
        elif src[i] == closer and src[i - 1] != "\\":
            depth -= 1
            if depth == 0:
                return i + 1
    return len(src)


def make_unit(kind: str, segments: list[tuple[int, str]], level: int = 0) -> Unit | None:
    """Join (line, text) segments with spaces, remembering where each source line starts."""
    text, lines = "", []
    for lineno, seg in segments:
        seg = re.sub(r"\s+", " ", seg).strip()
        if not seg:
            continue
        if text:
            text += " "
        lines.append((len(text), lineno))
        text += seg
    return Unit(kind, text, lines, level) if count_words(text) else None


def pull_out(src: str, opener: re.Pattern[str], kind: str) -> tuple[str, list[tuple[int, str, str]]]:
    """Remove every `opener` + balanced group from `src`; return them as (line, kind, inner text)."""
    found = []
    pos = 0
    while m := opener.search(src, pos):
        end = balanced_end(src, m.end() - 1)
        inner = src[m.end() : end - 1]
        found.append((src.count("\n", 0, m.start()) + 1, kind, inner))
        src = src[: m.start()] + blank(src[m.start() : end]) + src[end:]
        pos = m.start()
    return src, found


def collect_units(
    prose: str, heading_re: re.Pattern[str], item_re: re.Pattern[str], clean: Callable[[str], str]
) -> list[Unit]:
    units: list[Unit | None] = []
    kind, buf = "para", []

    def flush() -> None:
        nonlocal kind, buf
        if buf:
            units.append(make_unit(kind, buf))
        kind, buf = "para", []

    for lineno, raw in enumerate(prose.splitlines(), start=1):
        heading, item = heading_re.match(raw), item_re.match(raw)
        if heading:
            flush()
            units.append(make_unit("heading", [(lineno, clean(raw[heading.end() :]))], len(heading.group(1))))
        elif item:
            flush()
            kind, buf = "item", [(lineno, clean(raw[item.end() :]))]
        elif not raw.strip():
            flush()
        else:
            buf.append((lineno, clean(raw)))
    flush()
    return [u for u in units if u]


def extra_units(found: list[tuple[int, str, str]], clean: Callable[[str], str]) -> list[Unit]:
    units = [
        make_unit(kind, [(line + i, clean(part)) for i, part in enumerate(inner.splitlines())])
        for line, kind, inner in found
    ]
    return [u for u in units if u]


# ---------------------------------------------------------------------------
# Typst
# ---------------------------------------------------------------------------

# Calls that place or arrange material instead of adding words to the running text.
TYPST_DROP = {
    "import", "include", "let", "set", "show", "figure", "table", "grid", "stack", "align", "place", "v", "h",
    "image", "pagebreak", "colbreak", "linebreak", "parbreak", "context", "metadata",
}  # fmt: skip


def is_code_block(node: Node, src: str) -> bool:
    text = src[node.start : node.end]
    return node.kind == "raw" and text.startswith("```") and "\n" in text


def typst_markup(src: str, nodes: list[Node], start: int, end: int, notes: list[tuple[int, str, str]]) -> str:
    """Markup between two offsets with every node reduced to prose. Line breaks are kept."""
    out = ""
    for node in nodes:
        out += src[start : node.start] + typst_prose(src, node, notes)
        start = node.end
    return out + src[start:end]


def typst_prose(src: str, node: Node, notes: list[tuple[int, str, str]]) -> str:
    """What a node adds to the prose: its text, a one-word token, or only its line breaks."""
    text = src[node.start : node.end]
    if node.kind == "comment":
        # The NUL marks the line as used, because a comment line does not end a Typst paragraph.
        return "\0" + "\n\0" * text.count("\n")
    if node.kind == "raw":
        return blank(text) if is_code_block(node, src) else "CODE" + blank(text)
    if node.kind == "math":
        display = text[1:2].isspace() and text[-2:-1].isspace()
        return blank(text) if display else "MATH" + blank(text)
    if node.kind == "string":
        return text[1:-1]
    if node.kind == "markup":
        return typst_markup(src, node.children, node.start + 1, node.end - 1, notes)
    if node.name.split(".")[0] in TYPST_DROP:
        return blank(text)
    if node.name in ("cite", "ref"):
        return "REF" + blank(text)

    out, at, bodies = "", node.start, 0
    for child in node.children:
        if child.kind == "markup" or any(n.kind == "markup" for n in child.walk()):
            out += blank(src[at : child.start]) + (" " if bodies else "") + typst_prose(src, child, notes)
            at, bodies = child.end, bodies + 1
    out += blank(src[at : node.end])
    if node.name == "footnote":
        notes.append((src.count("\n", 0, node.start) + 1, "footnote", out))
        return blank(text)
    if node.name == "link":
        return out + " LINK"
    return out if bodies else "CODE" + out


def clean_typst(text: str) -> str:
    text = re.sub(r"(?<!\\)@[\w:.-]*\w(?:\[[^\]]*\])?", "REF", text)
    text = re.sub(r"(?<!\\)<[\w:.-]+>", "", text)
    text = re.sub(r"(?<![\w\\])[*_]+|(?<!\\)[*_]+(?!\w)", "", text)
    text = re.sub(r"(?<!\\)[\[\]]|\0", "", text)
    return text.replace("\\ ", " ").replace("~", " ").replace("---", "\u2014").replace("\\", "")


def parse_typst(path: Path, src: str) -> Doc:
    root = Scanner(src).root
    code = []
    for node in root.walk():
        if is_code_block(node, src):
            line_start = src.rfind("\n", 0, node.start) + 1
            indent = len(src[line_start:]) - len(src[line_start:].lstrip(" \t"))
            first = src.count("\n", 0, node.start) + 1
            body = src[node.start : node.end].splitlines()[1:-1]
            code += [(first + i, ln[indent:] if ln[:indent].isspace() else ln) for i, ln in enumerate(body, start=1)]

    visible = without(src, (n for n in root.walk() if n.kind == "comment" or is_code_block(n, src)), {"comment", "raw"})
    visible = without(visible, (n for n in root.children if n.name in ("import", "include")), {"code"})

    figures, captions = [], []
    drawn = without(src, root.walk(), {"comment", "raw", "math"})
    for fig, _ in figure_nodes(root):
        figures.append((src.count("\n", 0, fig.start) + 1, drawn[fig.start : fig.end]))
        for child in fig.walk():
            if re.search(r"\bcaption:\s*$", src[max(fig.start, child.start - 40) : child.start]):
                captions.append((src.count("\n", 0, child.start) + 1, "caption", typst_prose(src, child, [])))

    footnotes: list[tuple[int, str, str]] = []
    prose = typst_markup(src, root.children, 0, len(src), footnotes)
    units = collect_units(prose, re.compile(r"^\s*(=+)\s+"), re.compile(r"^\s*(?:[-+/]|\d+\.)\s+"), clean_typst)
    units += extra_units(captions + footnotes, clean_typst)
    return Doc(path, units, code, figures, visible)


# ---------------------------------------------------------------------------
# LaTeX
# ---------------------------------------------------------------------------

TEX_CODE_ENVS = "lstlisting|verbatim|Verbatim|minted|alltt"
TEX_FIGURE_ENVS = r"figure\*?|tikzpicture|wrapfigure"
TEX_DROP_ENVS = r"table\*?|tabular\*?|equation\*?|align\*?|gather\*?|multline\*?|displaymath|algorithm\*?|thebibliography"
TEX_LEVELS = {"chapter": 1, "section": 1, "subsection": 2, "subsubsection": 3, "paragraph": 4}


def tex_env(names: str) -> re.Pattern[str]:
    return re.compile(rf"\\begin\{{({names})\}}(.*?)\\end\{{\1\}}", re.S)


def clean_latex(text: str) -> str:
    text = re.sub(r"\\href\{[^}]*\}\{([^}]*)\}", r"\1 LINK", text)
    text = re.sub(r"\\url\{[^}]*\}", "LINK", text)
    text = re.sub(r"\\(?:auto|c|C|eq|page|name)?ref\*?\{[^}]*\}|\\\w*cite\w*\*?(?:\[[^\]]*\])*\{[^}]*\}", "REF", text)
    text = re.sub(r"\\(?:label|index|vspace|hspace|input|include)\*?\{[^}]*\}", "", text)
    text = re.sub(r"\\[A-Za-z]+\*?(?:\[[^\]]*\])?", " ", text)
    text = text.replace("---", "\u2014").replace("``", '"').replace("''", '"').replace("~", " ")
    return re.sub(r"[{}]|\\(?=[%&#$_])|\\[,;:!> ]", " ", text)


def parse_latex(path: Path, src: str) -> Doc:
    code = []
    for m in tex_env(TEX_CODE_ENVS).finditer(src):
        first = src.count("\n", 0, m.start(2)) + 1
        body = m.group(2).splitlines()
        code += [(first + i, ln) for i, ln in enumerate(body) if i > 0]  # line 0 holds the options

    src = tex_env(TEX_CODE_ENVS).sub(lambda m: blank(m.group(0)), src)
    visible = re.sub(r"(?<!\\)%[^\n]*", "", src)
    body = visible
    if (begin := body.find(r"\begin{document}")) >= 0:
        begin += len(r"\begin{document}")
        body = blank(body[:begin]) + body[begin:].replace(r"\end{document}", "")

    figures = [
        (body.count("\n", 0, m.start()) + 1, m.group(0)) for m in tex_env(TEX_FIGURE_ENVS).finditer(body)
    ]
    body = re.sub(r"\\(?:verb|lstinline)\*?(\W)(.*?)\1|\\(?:texttt|code|lstinline)\{[^}]*\}", "CODE", body)
    body = re.sub(r"\\\[.*?\\\]|\$\$.*?\$\$", lambda m: blank(m.group(0)), body, flags=re.S)
    body = re.sub(r"(?<!\\)\$[^$]+(?<!\\)\$|\\\(.*?\\\)", "MATH", body, flags=re.S)
    body, captions = pull_out(body, re.compile(r"\\caption(?:\[[^\]]*\])?\{"), "caption")
    for env in (TEX_FIGURE_ENVS, TEX_DROP_ENVS):
        body = tex_env(env).sub(lambda m: blank(m.group(0)), body)
    body, footnotes = pull_out(body, re.compile(r"\\footnote\{"), "footnote")

    names = "|".join(TEX_LEVELS)
    body = re.sub(
        rf"^[ \t]*\\({names})\*?(?:\[[^\]]*\])?\{{(.*)\}}[^\n]*$",
        lambda m: "=" * TEX_LEVELS[m.group(1)] + " " + m.group(2),
        body,
        flags=re.M,
    )
    body = re.sub(r"\\(?:begin|end)\{[^}]*\}(?:\[[^\]]*\])?", "", body)
    units = collect_units(body, re.compile(r"^(=+)\s+"), re.compile(r"^\s*\\item\b(?:\[[^\]]*\])?"), clean_latex)
    units += extra_units(captions + footnotes, clean_latex)
    return Doc(path, units, code, figures, visible)


PARSERS = {".typ": parse_typst, ".tex": parse_latex}


# ---------------------------------------------------------------------------
# Rules
# ---------------------------------------------------------------------------


def clip(text: str, limit: int = 60) -> str:
    return text if len(text) <= limit else text[: limit - 3].rstrip() + "..."


def split_sentences(text: str) -> list[str]:
    guarded = re.sub(ABBREVIATIONS, lambda m: m.group(0).replace(".", "\0"), text)
    parts = re.split(r"(?<=[.?!])[\"')\]]*\s+(?=[\"'(\[]*[A-Z0-9])", guarded)
    return [p.replace("\0", ".") for p in parts if count_words(p)]


def rule_chatter(doc: Doc) -> list[Finding]:
    found = []
    for u in doc.units:
        text = u.text.replace("\u2019", "'")
        allowed = [m.span() for m in SIGNPOST_RE.finditer(text)]
        for m in CHATTER_RE.finditer(text):
            if not any(a <= m.start() and m.end() <= b for a, b in allowed):
                found.append(Finding("chatter", u.line_at(m.start()), f'"{clip(m.group(0))}"'))
    return found


def rule_exclamation(doc: Doc) -> list[Finding]:
    return [
        Finding("exclamation", u.line_at(m.start()), f'"...{u.text[max(0, m.start() - 30) : m.end()]}"')
        for u in doc.units
        for m in re.finditer("!", u.text)
    ]


def rule_em_dash(doc: Doc) -> list[Finding]:
    found, seen, last = [], 0, None
    for u in sorted(doc.units, key=lambda u: u.line):
        for m in re.finditer(r"\u2014|\s(?:\u2013|--)\s", u.text):
            at = seen + count_words(u.text[: m.start()])
            if last is not None and at - last < PAGE_WORDS:
                found.append(
                    Finding("em-dash", u.line_at(m.start()), f"{at - last} word(s) after the previous one (minimum {PAGE_WORDS})")
                )
            last = at
        seen += u.words
    return found


def rule_list_wall(doc: Doc) -> list[Finding]:
    found = []
    body = [u for u in doc.units if u.kind in ("heading", "para", "item")]

    run: list[Unit] = []
    for u in [*body, None]:
        if u is not None and u.kind == "item":
            run.append(u)
            continue
        if len(run) > MAX_LIST_RUN:
            found.append(Finding("list-wall", run[0].line, f"{len(run)} list items in a row (limit {MAX_LIST_RUN})"))
        run = []

    sections: list[list[Unit]] = [[]]
    for u in body:
        if u.kind == "heading" and u.level <= 2:
            sections.append([])
        sections[-1].append(u)
    for section in sections:
        items = [u for u in section if u.kind == "item"]
        total = sum(u.words for u in section if u.kind != "heading")
        share = sum(u.words for u in items) / total if total else 0
        if len(items) > 1 and share > MAX_LIST_SHARE:
            found.append(
                Finding("list-wall", items[0].line, f"section is {share:.0%} list by words (limit {MAX_LIST_SHARE:.0%})")
            )
    return found


def rule_figure_scale(doc: Doc) -> list[Finding]:
    return [
        Finding("figure-scale", line + fig.count("\n", 0, m.start()), f"`{m.group(0)}` in a figure; draw at final size")
        for line, fig in doc.figures
        for m in FIGURE_SCALE_RE.finditer(fig)
    ]


def rule_leaked_path(doc: Doc) -> list[Finding]:
    return [
        Finding("leaked-path", i, f"internal path `{m.group(0).rstrip('.')}`")
        for i, ln in enumerate(doc.visible.splitlines(), start=1)
        for m in LEAK_RE.finditer(ln)
    ]


def rule_code_width(doc: Doc) -> list[Finding]:
    return [
        Finding("code-width", line, f"{len(text.rstrip())} characters (limit {CODE_COLUMNS}): `{clip(text.strip(), 50)}`")
        for line, text in doc.code
        if len(text.rstrip()) > CODE_COLUMNS
    ]


def rule_monotony(doc: Doc) -> list[Finding]:
    found = []
    for u in doc.units:
        if u.kind != "para":
            continue
        lengths = [count_words(s) for s in split_sentences(u.text)]
        if len(lengths) < MIN_SENTENCES:
            continue
        spread = statistics.pstdev(lengths)
        if spread < MIN_STDDEV:
            found.append(
                Finding(
                    "monotony",
                    u.line,
                    f"{len(lengths)} sentences, mean {statistics.fmean(lengths):.1f} words, std-dev {spread:.2f} "
                    f"(sample {statistics.stdev(lengths):.2f}, minimum {MIN_STDDEV}), lengths {lengths}",
                )
            )
    return found


def rule_ungrounded(doc: Doc) -> list[Finding]:
    return [
        Finding("ungrounded", u.line_at(m.start()), f'"{clip(m.group(0))}" has no benchmark or citation in its paragraph', True)
        for u in doc.units
        if u.kind in ("para", "item") and not GROUNDED_RE.search(u.text)
        for m in CLAIM_RE.finditer(u.text)
    ]


RULES: list[Callable[[Doc], list[Finding]]] = [
    rule_chatter,
    rule_exclamation,
    rule_em_dash,
    rule_list_wall,
    rule_figure_scale,
    rule_leaked_path,
    rule_code_width,
    rule_monotony,
    rule_ungrounded,
]


def detector_findings(doc: Doc) -> list[Finding]:
    """avoid-ai-writing findings, minus any that only object to an allowed signpost."""
    found = []
    for raw in run_avoid_ai_detector(doc.path, doc.markdown):
        message = raw.removeprefix(f"{doc.path}: ")
        quoted = re.search(r'"(.*)"', message)
        if quoted and SIGNPOST_RE.search(quoted.group(1)):
            continue
        found.append(Finding("detector", 0, message))
    return found


# ---------------------------------------------------------------------------
# Command line
# ---------------------------------------------------------------------------


@dataclass
class Report:
    path: Path
    findings: list[Finding]
    stats: dict[str, float | int]
    failures: Counter[str] = field(default_factory=Counter)


def cadence_stats(doc: Doc) -> dict[str, float | int]:
    paragraphs = [[count_words(s) for s in split_sentences(u.text)] for u in doc.units if u.kind == "para"]
    lengths = [n for p in paragraphs for n in p]
    scored = [statistics.pstdev(p) for p in paragraphs if len(p) >= MIN_SENTENCES]
    return {
        "words": sum(u.words for u in doc.units),
        "paragraphs": len(paragraphs),
        "scored": len(scored),
        "flagged": sum(s < MIN_STDDEV for s in scored),
        "median_stddev": round(statistics.median(scored), 2) if scored else 0.0,
        "mean_sentence": round(statistics.fmean(lengths), 1) if lengths else 0.0,
        "sentence_stddev": round(statistics.pstdev(lengths), 1) if lengths else 0.0,
    }


def lint(path: Path, strict_ungrounded: bool, with_detect: bool) -> Report:
    doc = PARSERS[path.suffix](path, path.read_text(encoding="utf-8"))
    findings = [f for rule in RULES for f in rule(doc)]
    if with_detect:
        findings += detector_findings(doc)
    findings.sort(key=lambda f: (f.line, f.rule))
    failures = Counter(f.rule for f in findings if not f.warning or strict_ungrounded)
    return Report(path, findings, cadence_stats(doc), failures)


def main() -> int:
    ap = argparse.ArgumentParser(
        description=__doc__.split("\n\n")[0], epilog="Exit status: 0 clean, 1 findings, 2 usage error."
    )
    ap.add_argument("files", nargs="+", type=Path, help=".typ or .tex section files")
    ap.add_argument("--strict-ungrounded", action="store_true", help="fail on ungrounded performance claims")
    ap.add_argument("--with-detect", action="store_true", help="also run avoid-ai-writing/scripts/detect.js")
    ap.add_argument("--json", action="store_true", help="print machine-readable results")
    args = ap.parse_args()
    for f in args.files:
        if f.suffix not in PARSERS:
            ap.error(f"{f}: expected .typ or .tex")
        if not f.is_file():
            ap.error(f"{f} does not exist")

    reports = [lint(f, args.strict_ungrounded, args.with_detect) for f in args.files]
    if args.json:
        payload = [
            {
                "path": str(r.path),
                "stats": r.stats,
                "failures": dict(r.failures),
                "findings": [vars(f) for f in r.findings],
            }
            for r in reports
        ]
        print(json.dumps(payload, indent=2))
        return 1 if any(r.failures for r in reports) else 0

    for r in reports:
        for f in r.findings:
            label = "warn" if f.warning and not args.strict_ungrounded else "FAIL"
            print(f"{r.path}:{f.line}: {label} [{f.rule}] {f.message}")
        s = r.stats
        verdict = ", ".join(f"{rule} {n}" for rule, n in sorted(r.failures.items())) or "clean"
        print(
            f"{r.path}: {verdict}. {s['words']} words; {s['flagged']} of {s['scored']} paragraphs with "
            f"{MIN_SENTENCES}+ sentences are monotone; median paragraph std-dev {s['median_stddev']}; "
            f"mean sentence {s['mean_sentence']} words\n"
        )
    return 1 if any(r.failures for r in reports) else 0


if __name__ == "__main__":
    raise SystemExit(main())
