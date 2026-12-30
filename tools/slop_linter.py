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
  parenthetical-overload
                 >1 non-trivial parenthetical aside in a body paragraph, or any prose parenthetical >12 words
  author-rollcall
                 `et al.` in body prose, or >1 researcher-lead study roll-call per chapter
  template-stamp `the subject of Section/@`, >2 "(is|was|are|were) therefore" per chapter,
                 >1 literal "Why ...?" / "If ..., why ...?" question per chapter, or consecutive
                 leaves opening with the same numeric-contrast template
  forward-jargon premature virtual-memory aliasing jargon (`virtually indexed`, `VIPT`, `page coloring`,
                 `synonym`) in `03-cpu-caches.typ` before Chapter 4 defines virtual pages
  detector       avoid-ai-writing findings, only with --with-detect

Rule that warns, and fails with --strict-ungrounded:
  ungrounded     a speedup or percentage claim in a paragraph with no figure, table, section,
                 citation, or link

Rules that warn, and fail with --strict-style:
  repeated-closer  two or more paragraphs starting with "This <noun> rests on"
  roadmap-wall     a multi-sentence body paragraph citing four or more distinct sections
  self-answer-qa   standalone "? Yes./No." answers, repeated "? Because", or 3+ "Why not" openers
  cadence-filler   an empty generic micro-sentence (<=8 words, no data/refs) padding cadence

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

ABBREVIATIONS = r"\b(?:e\.g|i\.e|vs|cf|et al|etc|approx|Fig|Figs|Eq|Sec|Dr|Mr|Ms|St|Inc)\.|(?:\bNo\.(?=\s*\d))"

RESTS_ON_RE = re.compile(r"^This\s+[a-z][a-z-]*\s+rests\s+on\b", re.I)
SELF_ANSWER_YN_RE = re.compile(r"\?[\"')\]\u201d]*\s+(?:Yes|No)\.(?=\s|$)")
SELF_ANSWER_BECAUSE_RE = re.compile(r"\?[\"')\]\u201d]*\s+Because\b")
WHY_NOT_RE = re.compile(r"^Why\s+not\b", re.I)
EMPTY_FRAME_RE = re.compile(
    r"^(?:The (?:obstacle|delay|price|slowdown|problem) (?:is|has|appears)\b"
    r"|(?:Two|Three|Four) things\b"
    r"|Nothing (?:is|in)\b"
    r"|The \w+ also says something about\b)",
    re.I,
)
TYPST_SEC_REF_RE = re.compile(r"(?<!\\)@(sec-[\w:.-]*\w)")
LATEX_SEC_REF_RE = re.compile(r"\\(?:auto|c|C|eq|page|name)?ref\*?\{(sec:[^}]+)\}")
STYLE_RULES = {"repeated-closer", "roadmap-wall", "self-answer-qa", "cadence-filler"}

MAX_PAREN_WORDS = 12
PURE_REF_PAREN_RE = re.compile(
    r"^(?:(?:see|cf\.?|in)\s+)?"
    r"(?:(?:REF|LINK|(?:Sections?|Chapters?|Figures?|Tables?|Listings?|Appendix|Appendices|Equations?)\s+[\dA-Z][\w.-]*)"
    r"(?:\s*(?:,|;|and|or|&)\s*(?:(?:see|cf\.?|in)\s+)?)*)+$",
    re.I,
)
SHORT_ENUM_PAREN_RE = re.compile(r"^[a-z0-9]{1,2}$", re.I)
ACRONYM_TOKEN_RE = re.compile(
    r"^(?:CODE|MATH|REF|LINK|[A-Z][A-Z0-9./_-]*|(?=[A-Za-z0-9./_-]*[A-Z][A-Za-z0-9./_-]*[A-Z])[A-Za-z0-9./_-]+"
    r"|[a-z][A-Z][A-Za-z0-9./_-]*|[A-Z]-cores?|[A-Za-z0-9]+-[0-9]+"
    r"|\d[\d.,%-]*|[\u00d7+\-*/]|KiB|MiB|GiB|TiB|KB|MB|GB|TB|B|ns|us|\u00b5s|\u03bcs|ms|s|Hz|MHz|GHz|GB/s|TB/s|MB/s"
    r"|bits?|bytes?|percent|cycles?|ways?|sets?|lines?|entries|cores?|each|or|and|to|per|of)$"
)
NON_ACRONYM_CONNECTORS = {
    "or", "and", "to", "per", "of", "each", "bit", "bits", "byte", "bytes", "percent",
    "cycle", "cycles", "way", "ways", "set", "sets", "line", "lines", "entries", "core", "cores",
    "\u00d7", "+", "-", "*", "/",
}

ET_AL_RE = re.compile(r"\bet\s+al\.", re.I)
RESEARCHER_LEAD_RE = re.compile(
    r"\b([A-Z][a-z]+)(?:,\s+[A-Z][a-z]+)*,?\s+and\s+([A-Z][a-z]+)"
    r"(?:\s+(?:measured|timed|reported|evaluated|studied|found)|['\u2019]s\s+(?:study|evaluation|paper|benchmark|measurements?))\b"
)
NON_AUTHOR_PROPER_NOUNS = {
    "Linux", "Windows", "Apple", "Intel", "Arm", "Nvidia", "Google", "Facebook", "Meta", "Microsoft",
    "Clang", "Python", "Rust", "Java", "Redis", "Oracle", "Postgres", "Unix", "Solaris", "Android",
}

SUBJECT_OF_RE = re.compile(r"\bthe\s+subject\s+of\s+(?:Section\b|REF\b)", re.I)
IS_THEREFORE_RE = re.compile(r"\b(?:is|was|are|were)\s+therefore\b", re.I)
WHY_QUESTION_RE = re.compile(
    r"(?:\b(?:Why not|Why would|Why does|Why do|Why must)\b.*\?|\bIf\b.+,\s*why\b.*\?)",
    re.I,
)
NUMERIC_CONTRAST_OPENER_RE = re.compile(r"\b(?:takes?|costs?|needs?|moves?)\b.+\b(?:yet|whereas|while)\b", re.I)
CH3_FORWARD_JARGON_RE = re.compile(r"\b(?:virtually\s+indexed|VIPT|page\s+coloring|synonyms?)\b", re.I)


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
    section_refs: tuple[str, ...] = ()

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


def make_unit(
    kind: str, segments: list[tuple[int, str]], level: int = 0, section_refs: tuple[str, ...] = ()
) -> Unit | None:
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
    return Unit(kind, text, lines, level, section_refs) if count_words(text) else None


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
    prose: str,
    heading_re: re.Pattern[str],
    item_re: re.Pattern[str],
    clean: Callable[[str], str],
    sec_ref_re: re.Pattern[str] | None = None,
) -> list[Unit]:
    units: list[Unit | None] = []
    kind, buf, refs = "para", [], []

    def flush() -> None:
        nonlocal kind, buf, refs
        if buf:
            units.append(make_unit(kind, buf, section_refs=tuple(refs)))
        kind, buf, refs = "para", [], []

    for lineno, raw in enumerate(prose.splitlines(), start=1):
        heading, item = heading_re.match(raw), item_re.match(raw)
        if heading:
            flush()
            tail = raw[heading.end() :]
            h_refs = tuple(sec_ref_re.findall(tail)) if sec_ref_re else ()
            units.append(make_unit("heading", [(lineno, clean(tail))], len(heading.group(1)), h_refs))
        elif item:
            flush()
            tail = raw[item.end() :]
            kind, buf = "item", [(lineno, clean(tail))]
            refs = sec_ref_re.findall(tail) if sec_ref_re else []
        elif not raw.strip():
            flush()
        else:
            if sec_ref_re:
                refs.extend(sec_ref_re.findall(raw))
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
    units = collect_units(
        prose, re.compile(r"^\s*(=+)\s+"), re.compile(r"^\s*(?:[-+/]|\d+\.)\s+"), clean_typst, TYPST_SEC_REF_RE
    )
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
    units = collect_units(
        body, re.compile(r"^(=+)\s+"), re.compile(r"^\s*\\item\b(?:\[[^\]]*\])?"), clean_latex, LATEX_SEC_REF_RE
    )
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


def rule_repeated_closer(doc: Doc) -> list[Finding]:
    matches = [u for u in doc.units if u.kind == "para" and RESTS_ON_RE.match(u.text)]
    if len(matches) < 2:
        return []
    return [
        Finding(
            "repeated-closer",
            u.line,
            'repeated "This ... rests on" closing template; state the dependency directly',
            warning=True,
        )
        for u in matches
    ]


def rule_roadmap_wall(doc: Doc) -> list[Finding]:
    found = []
    for u in doc.units:
        if u.kind != "para":
            continue
        distinct = set(u.section_refs)
        if len(distinct) >= 4 and len(split_sentences(u.text)) >= 2:
            found.append(
                Finding(
                    "roadmap-wall",
                    u.line,
                    f"{len(distinct)} distinct section references in one paragraph (limit 3); move links next to the claim that needs them",
                    warning=True,
                )
            )
    return found


def rule_self_answer_qa(doc: Doc) -> list[Finding]:
    found: list[Finding] = []
    because_hits: list[tuple[Unit, int]] = []
    why_not_hits: list[Unit] = []
    for u in doc.units:
        if u.kind != "para":
            continue
        for m in SELF_ANSWER_YN_RE.finditer(u.text):
            found.append(
                Finding(
                    "self-answer-qa",
                    u.line_at(m.start()),
                    'self-answered "? Yes./No." question; state the claim directly',
                    warning=True,
                )
            )
        if m := SELF_ANSWER_BECAUSE_RE.search(u.text):
            because_hits.append((u, m.start()))
        if WHY_NOT_RE.match(u.text):
            why_not_hits.append(u)
    if len(because_hits) >= 2:
        for u, pos in because_hits:
            found.append(
                Finding(
                    "self-answer-qa",
                    u.line_at(pos),
                    f'repeated "? Because" self-answered question ({len(because_hits)} in document)',
                    warning=True,
                )
            )
    if len(why_not_hits) >= 3:
        for u in why_not_hits:
            found.append(
                Finding(
                    "self-answer-qa",
                    u.line,
                    f'repeated "Why not" paragraph opener ({len(why_not_hits)} in document)',
                    warning=True,
                )
            )
    return found


def rule_cadence_filler(doc: Doc) -> list[Finding]:
    found = []
    for u in doc.units:
        if u.kind != "para":
            continue
        sentences = split_sentences(u.text)
        lengths = [count_words(s) for s in sentences]
        for idx, (sent, nwords) in enumerate(zip(sentences, lengths)):
            if nwords > 8 or re.search(r"\d|\b(?:CODE|MATH|REF|LINK)\b", sent):
                continue
            if not EMPTY_FRAME_RE.match(sent):
                continue
            remaining = lengths[:idx] + lengths[idx + 1 :]
            sensitive = (
                len(remaining) >= MIN_SENTENCES
                and statistics.pstdev(lengths) >= MIN_STDDEV
                and statistics.pstdev(remaining) < MIN_STDDEV
            )
            extra = " (removing it drops paragraph std-dev below 4.5)" if sensitive else ""
            pos = u.text.find(sent)
            found.append(
                Finding(
                    "cadence-filler",
                    u.line_at(max(0, pos)),
                    f'generic micro-sentence "{clip(sent)}" adds no concrete fact{extra}',
                    warning=True,
                )
            )
    return found


def extract_parentheticals(text: str) -> list[tuple[int, str]]:
    """Return top-level prose parentheticals as (start_offset, inner_text), skipping function calls like f(x)."""
    found: list[tuple[int, str]] = []
    i, n = 0, len(text)
    while i < n:
        if text[i] == "(" and (i == 0 or not (text[i - 1].isalnum() or text[i - 1] in "_`")):
            depth, j = 1, i + 1
            while j < n and depth > 0:
                if text[j] == "(":
                    depth += 1
                elif text[j] == ")":
                    depth -= 1
                j += 1
            if depth == 0:
                found.append((i, text[i + 1 : j - 1]))
                i = j
                continue
        i += 1
    return found


def is_exempt_parenthetical(inner: str) -> bool:
    """True for pure cross-references, short enumerators, or 1-4 word acronym/unit definitions."""
    s = inner.strip()
    if not s or PURE_REF_PAREN_RE.match(s) or SHORT_ENUM_PAREN_RE.match(s):
        return True
    if any(ch in s for ch in (",", ";", ":")):
        return False
    tokens = [tok.strip("\"'") for tok in s.split() if tok.strip("\"'")]
    if not (1 <= len(tokens) <= 4):
        return False
    if not all(ACRONYM_TOKEN_RE.match(tok) for tok in tokens):
        return False
    return any(tok not in NON_ACRONYM_CONNECTORS for tok in tokens)


def rule_parenthetical_overload(doc: Doc) -> list[Finding]:
    found: list[Finding] = []
    for u in doc.units:
        if u.kind not in ("para", "item"):
            continue
        non_trivial: list[tuple[int, str, int]] = []
        for pos, inner in extract_parentheticals(u.text):
            nwords = count_words(inner)
            if nwords > MAX_PAREN_WORDS:
                found.append(
                    Finding(
                        "parenthetical-overload",
                        u.line_at(pos),
                        f'parenthetical aside has {nwords} words (limit {MAX_PAREN_WORDS}): "({clip(inner, 48)})"; move secondary detail to #footnote[...]',
                    )
                )
                non_trivial.append((pos, inner, nwords))
            elif not is_exempt_parenthetical(inner):
                non_trivial.append((pos, inner, nwords))
        if len(non_trivial) > 1:
            pos, inner, _ = non_trivial[1]
            found.append(
                Finding(
                    "parenthetical-overload",
                    u.line_at(pos),
                    f'{len(non_trivial)} non-trivial parenthetical asides in one paragraph (limit 1); relocate "({clip(inner, 42)})" to #footnote[...] or prose',
                )
            )
    return found


def rule_author_rollcall(doc: Doc) -> list[Finding]:
    found: list[Finding] = []
    leads: list[tuple[Unit, int, str]] = []
    for u in doc.units:
        if u.kind not in ("para", "item"):
            continue
        for m in ET_AL_RE.finditer(u.text):
            found.append(
                Finding(
                    "author-rollcall",
                    u.line_at(m.start()),
                    '"et al." in body prose; lead with the phenomenon and place @citation silently at the end (or move study names to #footnote[...])',
                )
            )
        for m in RESEARCHER_LEAD_RE.finditer(u.text):
            first, last = m.group(1), m.group(2)
            if first in NON_AUTHOR_PROPER_NOUNS and last in NON_AUTHOR_PROPER_NOUNS:
                continue
            leads.append((u, m.start(), m.group(0)))
    if len(leads) > 1:
        for u, pos, snippet in leads:
            found.append(
                Finding(
                    "author-rollcall",
                    u.line_at(pos),
                    f'repeated researcher-lead phrasing "{clip(snippet)}" ({len(leads)} in chapter, limit 1); lead with the phenomenon and cite silently',
                )
            )
    return found


def rule_template_stamp(doc: Doc) -> list[Finding]:
    found: list[Finding] = []
    therefore_hits: list[tuple[Unit, int, str]] = []
    why_hits: list[tuple[Unit, int, str]] = []

    for u in doc.units:
        if u.kind not in ("para", "item"):
            continue
        for m in SUBJECT_OF_RE.finditer(u.text):
            found.append(
                Finding(
                    "template-stamp",
                    u.line_at(m.start()),
                    f'cloned closing phrase "{m.group(0)}"; write a natural conceptual bridge to the next chapter',
                )
            )
        for m in IS_THEREFORE_RE.finditer(u.text):
            therefore_hits.append((u, m.start(), m.group(0)))
        for sent in split_sentences(u.text):
            if WHY_QUESTION_RE.search(sent):
                pos = u.text.find(sent)
                why_hits.append((u, max(0, pos), sent))

    if len(therefore_hits) > 2:
        for u, pos, phrase in therefore_hits:
            found.append(
                Finding(
                    "template-stamp",
                    u.line_at(pos),
                    f'"{phrase}" verdict glue used {len(therefore_hits)} times in chapter (limit 2); state the rule directly',
                )
            )
    if len(why_hits) > 1:
        for u, pos, sent in why_hits:
            found.append(
                Finding(
                    "template-stamp",
                    u.line_at(pos),
                    f'{len(why_hits)} literal "why" question(s) in chapter (limit 1): "{clip(sent, 50)}"',
                )
            )

    # Check consecutive level-2 leaves opening with the same numeric-contrast template.
    leaf_openers: list[tuple[Unit, str]] = []
    expect_opener = False
    for u in doc.units:
        if u.kind == "heading":
            expect_opener = u.level == 2
        elif u.kind == "para" and expect_opener:
            sents = split_sentences(u.text)
            if sents:
                leaf_openers.append((u, sents[0]))
            expect_opener = False
    for (prev_u, prev_s), (cur_u, cur_s) in zip(leaf_openers, leaf_openers[1:]):
        if NUMERIC_CONTRAST_OPENER_RE.search(prev_s) and NUMERIC_CONTRAST_OPENER_RE.search(cur_s):
            found.append(
                Finding(
                    "template-stamp",
                    cur_u.line,
                    f'consecutive leaf opens with the same numeric-contrast template as line {prev_u.line}; vary the opening',
                )
            )
    return found


def rule_forward_jargon(doc: Doc) -> list[Finding]:
    if doc.path.name != "03-cpu-caches.typ":
        return []
    return [
        Finding(
            "forward-jargon",
            u.line_at(m.start()),
            f'"{m.group(0)}" appears in Chapter 3 before Chapter 4 defines virtual pages; defer virtual-aliasing details to @sec-parallel-translation',
        )
        for u in doc.units
        for m in CH3_FORWARD_JARGON_RE.finditer(u.text)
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
    rule_parenthetical_overload,
    rule_author_rollcall,
    rule_template_stamp,
    rule_forward_jargon,
    rule_ungrounded,
    rule_repeated_closer,
    rule_roadmap_wall,
    rule_self_answer_qa,
    rule_cadence_filler,
]


def is_failure(finding: Finding, strict_ungrounded: bool, strict_style: bool = False) -> bool:
    if not finding.warning:
        return True
    if finding.rule == "ungrounded":
        return strict_ungrounded
    if finding.rule in STYLE_RULES:
        return strict_style
    return False


def detector_findings(doc: Doc) -> list[Finding]:
    """avoid-ai-writing findings, minus any that only object to an allowed signpost."""
    found = []
    for raw in run_avoid_ai_detector(doc.path, doc.markdown):
        message = raw.removeprefix(f"{doc.path}: ")
        quoted = re.search(r'"(.*)"', message)
        if quoted and len(quoted.group(1)) <= 45 and SIGNPOST_RE.search(quoted.group(1)):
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
        "long_pct": round(100.0 * sum(n >= 30 for n in lengths) / len(lengths), 1) if lengths else 0.0,
        "short_para_pct": round(100.0 * sum(len(p) <= 3 for p in paragraphs) / len(paragraphs), 1) if paragraphs else 0.0,
    }


def lint(path: Path, strict_ungrounded: bool, with_detect: bool, strict_style: bool = False) -> Report:
    doc = PARSERS[path.suffix](path, path.read_text(encoding="utf-8"))
    findings = [f for rule in RULES for f in rule(doc)]
    if with_detect:
        findings += detector_findings(doc)
    findings.sort(key=lambda f: (f.line, f.rule))
    failures = Counter(f.rule for f in findings if is_failure(f, strict_ungrounded, strict_style))
    return Report(path, findings, cadence_stats(doc), failures)


def main() -> int:
    ap = argparse.ArgumentParser(
        description=__doc__.split("\n\n")[0], epilog="Exit status: 0 clean, 1 findings, 2 usage error."
    )
    ap.add_argument("files", nargs="+", type=Path, help=".typ or .tex section files")
    ap.add_argument("--strict-ungrounded", action="store_true", help="fail on ungrounded performance claims")
    ap.add_argument("--strict-style", action="store_true", help="fail on style template advisories")
    ap.add_argument("--with-detect", action="store_true", help="also run avoid-ai-writing/scripts/detect.js")
    ap.add_argument("--json", action="store_true", help="print machine-readable results")
    args = ap.parse_args()
    for f in args.files:
        if f.suffix not in PARSERS:
            ap.error(f"{f}: expected .typ or .tex")
        if not f.is_file():
            ap.error(f"{f} does not exist")

    reports = [lint(f, args.strict_ungrounded, args.with_detect, args.strict_style) for f in args.files]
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
            label = "FAIL" if is_failure(f, args.strict_ungrounded, args.strict_style) else "warn"
            print(f"{r.path}:{f.line}: {label} [{f.rule}] {f.message}")
        s = r.stats
        verdict = ", ".join(f"{rule} {n}" for rule, n in sorted(r.failures.items())) or "clean"
        print(
            f"{r.path}: {verdict}. {s['words']} words; {s['flagged']} of {s['scored']} paragraphs with "
            f"{MIN_SENTENCES}+ sentences are monotone; median paragraph std-dev {s['median_stddev']}; "
            f"mean sentence {s['mean_sentence']} words ({s['long_pct']}% >=30w, {s['short_para_pct']}% <=3-sent paras)\n"
        )
    return 1 if any(r.failures for r in reports) else 0


if __name__ == "__main__":
    raise SystemExit(main())
