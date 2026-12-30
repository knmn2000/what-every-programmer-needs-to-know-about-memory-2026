#!/usr/bin/env python3
"""Tests for the prose gate, the figure gate, and the cross-references between the planning files.

  LinterTest      slop_linter.py on small .typ files that must pass or must fail
  FigureTest      check_figure.py, including real Typst renders at 300 PPI
  StateTest       ids, budgets, page tables and citations across state/, book/references.bib and the skills
  StateFaultTest  proof that StateTest notices damage: each case breaks one link in a copy of the state

Run `python3 tools/test_gates.py`. It exits 0 only when every test passes. Renders go to book/build/, which git
ignores.
"""

from __future__ import annotations

import copy
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from collections import Counter
from collections.abc import Callable, Iterator
from dataclasses import dataclass
from pathlib import Path

import yaml

import check_figure
import slop_linter

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "book" / "build" / "gate-tests"
TYPST = shutil.which("typst") or shutil.which("typst", path=str(Path.home() / ".local" / "bin"))


# ---------------------------------------------------------------------------
# slop_linter.py
# ---------------------------------------------------------------------------

EVEN = "The cache holds five lines. The next load hits again. The third load must wait. The last load comes home."
UNEVEN = (
    "The cache holds five lines. The next load hits again, because the prefetcher saw two misses at the same "
    "stride and fetched the line early. It waits. The last load comes home."
)


class LinterTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.file = Path(tmp.name) / "leaf.typ"

    def lint(self, text: str) -> slop_linter.Report:
        self.file.write_text(text, encoding="utf-8")
        return slop_linter.lint(self.file, strict_ungrounded=False, with_detect=False)

    def lengths(self, text: str) -> list[list[int]]:
        self.file.write_text(text, encoding="utf-8")
        doc = slop_linter.parse_typst(self.file, text)
        return [
            [slop_linter.count_words(s) for s in slop_linter.split_sentences(u.text)]
            for u in doc.units
            if u.kind == "para"
        ]

    def test_banned_words_outside_prose_are_ignored(self) -> None:
        cases = {
            "fenced code": "```c\n// let's dive\nint crucially;\n```",
            "indented fenced code": "- Item.\n  ```c\n  int crucially;\n  ```",
            "code block in a wrapper": "#mf-code[```c\nint crucially;\n```]",
            "inline code": "Call `crucially()` once.",
            "inline triple backticks": "Call ```c crucially()``` once.",
            "inline math": 'The value $x_"crucially"$ holds.',
            "display math": '$ sum_i "crucially" $',
            "multi-line display math": '$\n  a = "crucially" \\\n  b\n$',
            "table cell": "#table(\n  columns: 2,\n  [crucially], [game-changer],\n)",
            "table cell with a stray parenthesis": "#table(columns: 1, [a) b], [crucially])",
            "figure body": "#figure(\n  box[crucially],\n  caption: [A box.],\n) <fig-a>",
            "code in a figure": '#figure(\n  ```c\n  f(")"); // crucially )\n  ```,\n  caption: [Code.],\n) <lst-a>',
            "floating figure": '#place(top, scope: "parent", float: true, figure(box[crucially], caption: [A.]))',
            "line comment": "// crucially",
            "trailing comment": "The load waits. // crucially",
            "block comment": "/* crucially\n   let's dive */",
            "nested block comment": "/* a /* b */ crucially */",
            "comment inside a figure": "#figure(\n  box[A], // crucially )\n  caption: [A.],\n)",
            "label at the end of a line": "= Title <crucially>",
            "label inside a line": "The load #box[A] <crucially> waits.",
            "reference": "See @crucially for the walk.",
            "let binding": '#let note = "crucially"',
            "set rule": '#set document(title: "crucially")',
            "link target": '#link("https://a.example/crucially")[The manual] says so.',
        }
        for name, text in cases.items():
            with self.subTest(name):
                self.assertEqual(dict(self.lint(text + "\n").failures), {})

    def test_banned_words_in_prose_are_reported_on_their_line(self) -> None:
        cases = {
            "paragraph": ("The load, crucially, waits.", 1),
            "curly apostrophe": ("Now let\u2019s dive into caches.", 1),
            "split across lines": ("Now let's\ndive into caches.", 1),
            "emphasis inside the phrase": ("Now let's *dive* into caches.", 1),
            "strong call": ("#strong[Crucially] the load waits.", 1),
            "custom call": ("#aside(width: 50%)[The load, crucially, waits.]", 1),
            "conditional content": ("#if true [\n  The load, crucially, waits.\n]", 2),
            "heading": ("= A game-changer <sec-a>", 1),
            "list item": ("- It crucially waits.", 1),
            "term list": ("/ Load: It crucially waits.", 1),
            "footnote": ("The load waits.#footnote[It crucially waits.]", 1),
            "link text": ('#link("https://a.example")[Crucially] it waits.', 1),
            "caption": ("#figure(\n  box[A],\n  caption: [It crucially waits.],\n)", 3),
            "caption given as a string": ('#figure(\n  box[A],\n  caption: "It crucially waits.",\n)', 3),
            "after a URL on the same line": ("See https://a.example/b and, crucially, wait.", 1),
            "after a comment": ("/* a /* b */ c */\nThe load crucially waits.", 2),
            "after an unbalanced parenthesis in a caption": (
                "#figure(box[a) b], caption: [Case :( here.])\n\nThe load crucially waits.",
                3,
            ),
            "after code that names a figure": ("Type `#figure(` first.\n\nThe load crucially waits.", 3),
            "after a commented-out figure": ("// #figure(\n\nThe load crucially waits.", 3),
            "after an escaped dollar": ("It costs \\$5 and, crucially, \\$6.", 1),
        }
        for name, (text, line) in cases.items():
            with self.subTest(name):
                found = [(f.rule, f.line) for f in self.lint(text + "\n").findings]
                self.assertEqual(found, [("chatter", line)])

    def test_teaching_signposts_are_allowed(self) -> None:
        text = "Suppose we double the stride. Notice what happens to the set index.\n"
        self.assertEqual(dict(self.lint(text).failures), {})

    def test_sentence_lengths_count_each_construct_once(self) -> None:
        cases = {
            "code, math and references are one word": (
                "The field `a b c d` holds $x + y + z$ bytes. See @fig-a now.",
                [[6, 3]],
            ),
            "labels and comments add nothing": ("The load waits <here>. // not counted at all\nIt ends.", [[3, 2]]),
            "a comment line keeps the paragraph whole": ("The load waits.\n// aside\nIt ends.", [[3, 2]]),
            "a blank line ends the paragraph": ("The load waits.\n\nIt ends.", [[3], [2]]),
            "a figure ends the paragraph": ("The load waits.\n#figure(\n  box[A b c],\n)\nIt ends.", [[3], [2]]),
            "abbreviations do not end a sentence": ("Use a fence, e.g. DMB, or wait. It ends.", [[7, 2]]),
            "an abbreviation inside a word does": ("Set both envs. The load waits.", [[3, 3]]),
        }
        for name, (text, expected) in cases.items():
            with self.subTest(name):
                self.assertEqual(self.lengths(text + "\n"), expected)

    def test_monotony(self) -> None:
        def paragraph(*lengths: int) -> str:
            return " ".join("Word" + " word" * (n - 1) + "." for n in lengths)

        cases = {
            "even sentences": (EVEN, 1),
            "uneven sentences": (UNEVEN, 0),
            "three sentences are too few to judge": (EVEN.rsplit(". ", 1)[0] + ".", 0),
            "just under the limit": (paragraph(2, 10, 2, 10), 1),
            "exactly at the limit": (paragraph(1, 10, 1, 10), 0),
            "code does not add variety": (EVEN + "\n```c\nint one_long_line_of_code;\n```", 1),
            "a comment does not add variety": (EVEN.replace("lines.", "lines. /* a b c d e f g h i j k l */"), 1),
            "a comment line does not hide it": (EVEN.replace(". The third", ".\n// aside\nThe third"), 1),
            "each paragraph is judged alone": (EVEN + "\n\n" + UNEVEN + "\n\n" + EVEN, 2),
        }
        for name, (text, expected) in cases.items():
            with self.subTest(name):
                self.assertEqual(self.lint(text + "\n").failures["monotony"], expected)

    def test_other_rules(self) -> None:
        items = "\n".join(f"- Item {n}." for n in range(6))
        cases = {
            "exclamation in prose": ("The load waits!", {"exclamation": 1}),
            "exclamation in code": ("Test `!ready` first.", {}),
            "two em dashes on a page": ("One --- two --- three.", {"em-dash": 1}),
            "six list items": (f"{UNEVEN}\n\n{items}", {"list-wall": 1}),
            "code of 46 columns": (f"```c\n{'x' * 46}\n```", {}),
            "code of 47 columns": (f"```c\n{'x' * 47}\n```", {"code-width": 1}),
            "list indentation is not code width": (f"- Item.\n  ```c\n  {'x' * 46}\n  ```", {}),
            "scaled figure": ("#figure(scale(80%)[A], caption: [A.])", {"figure-scale": 1}),
            "scale in a listing": ("#figure(```c\nscale(2);\n```, caption: [A.])", {}),
            "internal path": ("See `state/opinions.yaml` for more.", {"leaked-path": 1}),
            "internal path in a comment": ("// See state/opinions.yaml", {}),
        }
        for name, (text, expected) in cases.items():
            with self.subTest(name):
                self.assertEqual(dict(self.lint(text + "\n").failures), expected)

    def test_style_advisories_and_no_split(self) -> None:
        self.assertEqual(self.lengths("Does a larger cache help? No. Extra capacity removes only capacity misses.\n"), [[5, 1, 6]])
        self.assertEqual(self.lengths("See issue No. 7 in the errata. It ends.\n"), [[7, 2]])

        text = (
            "Does a larger cache help? No. Extra capacity removes only capacity misses.\n\n"
            "This advice rests on line size. It links @sec-a, @sec-b, @sec-c and @sec-d.\n\n"
            "This verdict rests on latency in memory hierarchies. Two things defeat it. A hardware prefetcher "
            "operating on physical addresses stops at every page boundary, because the next virtual page maps "
            "anywhere in memory. A random pointer walk offers no regular stride to predict at all. "
            "The core waits on every single load from main memory.\n"
        )
        self.file.write_text(text, encoding="utf-8")
        default_rep = slop_linter.lint(self.file, strict_ungrounded=False, with_detect=False, strict_style=False)
        ungrounded_rep = slop_linter.lint(self.file, strict_ungrounded=True, with_detect=False, strict_style=False)
        strict_rep = slop_linter.lint(self.file, strict_ungrounded=False, with_detect=False, strict_style=True)

        self.assertEqual(dict(default_rep.failures), {})
        self.assertEqual(dict(ungrounded_rep.failures), {})
        self.assertEqual(
            set(strict_rep.failures),
            {"self-answer-qa", "repeated-closer", "roadmap-wall", "cadence-filler"},
        )

        # Short measured results, invariants, and bibliography clusters must not trigger style warnings.
        clean_text = (
            "Latency fell from 4.42 to 1.03 ns. At most one valid way matches. "
            "Host A reports one thread per core. The architecture manuals and published papers "
            "@intel-sdm, @intel-opt, @arm-arm and @lam-1991 describe the complete cache lookup "
            "and stride-conflict model across multiple processor families.\n"
        )
        self.file.write_text(clean_text, encoding="utf-8")
        clean_rep = slop_linter.lint(self.file, strict_ungrounded=False, with_detect=False, strict_style=True)
        self.assertEqual(clean_rep.findings, [])

    def test_academic_ai_rules(self) -> None:
        # 1. Parenthetical overload: >1 non-trivial aside or >12 words fails; acronyms, refs, and footnotes pass.
        ok_parens = (
            "The Translation Lookaside Buffer (TLB) caches recent mappings over PCI Express (PCIe) and Virtual "
            "Memory Areas (VMAs) using 48 KiB / (12 \u00d7 64 B) sets (as on Host A) before a walk starts (@sec-page-walk)."
            "#footnote[Secondary SKU exceptions, kernel paths, and long cross-vendor caveats live cleanly in footnotes "
            "without cluttering the main explanation (even with extra parenthetical notes inside the footnote).]\n"
        )
        self.assertEqual(dict(self.lint(ok_parens).failures), {})

        two_asides = (
            "A walk reads four tables (skipping the root on 47-bit systems) before checking flags "
            "(matching the write permission bit).\n"
        )
        self.assertEqual(self.lint(two_asides).failures["parenthetical-overload"], 1)

        long_aside = (
            "On-die correction fixes single cell flips inside the DRAM chip "
            "(separate Error Check and Scrub commands can tally thresholded internal errors in mode registers, "
            "but ordinary reads stay silent).\n"
        )
        self.assertEqual(self.lint(long_aside).failures["parenthetical-overload"], 1)

        # 2. Author roll-call: et al. fails in body prose, passes in footnotes/captions; >1 researcher lead fails.
        et_al_ok = (
            "Throughput dropped near zero once the page cache filled @crotty-2022."
            "#footnote[Crotty et al. measured this on a 64-core EPYC 7713 @crotty-2022.]\n"
            "#figure(box[A], caption: [Data from Kumar et al. @kumar-latr-2018.])\n"
        )
        self.assertEqual(dict(self.lint(et_al_ok).failures), {})

        et_al_bad = "In Noh et al.'s evaluation, synchronous tagging slowed integer programs.\n"
        self.assertEqual(self.lint(et_al_bad).failures["author-rollcall"], 1)

        two_leads = (
            "Morgan, Painter, and Stewart timed cache transfers across sockets.\n\n"
            "Guo, Shriver, and Liu measured paging overheads under contention.\n"
        )
        self.assertEqual(self.lint(two_leads).failures["author-rollcall"], 2)

        # 3. Template-stamp checks: "the subject of", >2 "is therefore", >1 "Why ...?", consecutive contrast openers.
        subject_bad = "Instruction fetch stalls are the subject of @sec-instruction-supply.\n"
        self.assertEqual(self.lint(subject_bad).failures["template-stamp"], 1)

        therefore_bad = (
            "The first rule is therefore clear.\n\n"
            "The second limit was therefore binding.\n\n"
            "Large pages are therefore costly on sparse heaps.\n"
        )
        self.assertEqual(self.lint(therefore_bad).failures["template-stamp"], 3)

        why_bad = (
            "Why not build one large L1 that absorbs a 1.5 MiB working set? Larger arrays have longer wires.\n\n"
            "If huge pages help, why not enable them everywhere? Clearing takes time.\n"
        )
        self.assertEqual(self.lint(why_bad).failures["template-stamp"], 2)

        consec_bad = (
            "== First leaf\n\n"
            "A local load takes 1 ns, whereas a DRAM load takes 100 ns.\n\n"
            "== Second leaf\n\n"
            "A cold walk costs 375 ns, while a TLB hit returns in 1 cycle.\n"
        )
        self.assertEqual(self.lint(consec_bad).failures["template-stamp"], 1)

        # 4. Chapter 3 forward-jargon check triggers only on 03-cpu-caches.typ.
        ch3 = self.file.parent / "03-cpu-caches.typ"
        ch3.write_text("A virtually indexed cache avoids synonyms with page coloring.\n", encoding="utf-8")
        ch3_rep = slop_linter.lint(ch3, strict_ungrounded=False, with_detect=False)
        self.assertEqual(ch3_rep.failures["forward-jargon"], 3)

        ch4 = self.file.parent / "04-virtual-memory.typ"
        ch4.write_text("A virtually indexed cache avoids synonyms with page coloring.\n", encoding="utf-8")
        ch4_rep = slop_linter.lint(ch4, strict_ungrounded=False, with_detect=False)
        self.assertEqual(ch4_rep.failures["forward-jargon"], 0)

    def test_exit_status(self) -> None:
        for text, expected in ((UNEVEN, 0), (EVEN, 1)):
            self.file.write_text(text + "\n", encoding="utf-8")
            run = subprocess.run([sys.executable, slop_linter.__file__, str(self.file)], capture_output=True, text=True)
            self.assertEqual(run.returncode, expected, run.stdout + run.stderr)


# ---------------------------------------------------------------------------
# check_figure.py
# ---------------------------------------------------------------------------

LIBRARY = ROOT / "book" / "memfig.typ"

# Name -> (figure source, text that the failure must contain, or None for a pass).
RENDERS = {
    "nodes": (
        "#figure(mf-canvas(240pt, 60pt)[\n"
        "  #mf-at(4pt, 4pt, mf-node(64pt, 26pt, [Core]))\n"
        "  #mf-at(150pt, 4pt, mf-node(64pt, 26pt, [L2], accent: true))\n"
        "  #mf-ortho(68pt, 17pt, 150pt, 17pt)\n"
        "], kind: image, caption: [Two nodes, `scale(` and a stray ) here.]) <nodes>",
        None,
    ),
    "text-at-the-edge": ("#figure(box(width: 100%, height: 0.5in)[#align(bottom + right)[Typography]], caption: [A.]) <text-at-the-edge>", None),
    "tall-table": ("#figure(table(columns: 3in, rows: 3.2in, [A]), caption: [A.]) <tall-table>", None),
    "too-tall": ("#figure(rect(width: 3in, height: 3.2in), caption: [A.]) <too-tall>", "of the text height"),
    "too-wide": ("#figure(rect(width: 4in, height: 1in), caption: [A.]) <too-wide>", "in wide but has"),
    "sliver": ("#figure(rect(width: 3.2in, height: 0.1in), caption: [A.]) <sliver>", "aspect ratio 32.00"),
    "tower": ("#figure(rect(width: 0.5in, height: 2in), caption: [A.]) <tower>", "aspect ratio 0.25"),
    "clipped-right": (
        "#figure(box(width: 100%, height: 1in, place(right + horizon, dx: 9pt, line(length: 20pt))), caption: [A.]) <clipped-right>",
        "right edge",
    ),
    "clipped-top": (
        "#figure(box(width: 2in, height: 1in, place(top, dx: 1in, dy: -9pt, line(angle: 90deg, length: 20pt))), caption: [A.]) <clipped-top>",
        "top edge",
    ),
    "broken": ("#figure(no-such-function(), caption: [A.]) <broken>", "unknown variable"),
}


class FigureTest(unittest.TestCase):
    def test_banned_constructs(self) -> None:
        palette = check_figure.load_palette(LIBRARY)
        cases = {
            "scale call": ("#figure(scale(80%, rect()))", "scale("),
            "scale call in markup": ("#figure([#scale(x: 50%)[A]])", "scale("),
            "shadow": ("#figure(mp-shadow(rect()))", "mp-shadow"),
            "blue pastel": ("#figure(rect(fill: mp-pastel-blue))", "v1.0 fill"),
            "green pastel": ("#figure(rect(fill: mp-pastel-green))", "v1.0 fill"),
            "gradient": ("#figure(rect(fill: gradient.linear(white, black)))", "gradient"),
            "named color": ("#figure(rect(fill: red))", "named color"),
            "color outside the palette": ('#figure(rect(fill: rgb("#ff00ff")))', "#ff00ff"),
            "two accents": ("#figure([#mf-node(accent: true) #mf-node(accent: \"slate\")])", "two accent colors"),
        }
        for name, (source, message) in cases.items():
            with self.subTest(name):
                self.assertIn(message, " ".join(check_figure.static_errors(source, palette)))

    def test_text_that_only_mentions_a_banned_construct(self) -> None:
        palette = check_figure.load_palette(LIBRARY)
        cases = {
            "listing": "#figure(```c\nscale(2); /* mp-shadow */\n```)",
            "caption code": "#figure(rect(), caption: [Never call `scale(80%)`.])",
            "comment": "#figure(rect(), // was scale(80%, mp-shadow())\n)",
            "nested comment": "#figure(rect() /* a /* b */ mp-pastel-blue */)",
            "longer name": "#figure(log-scale(rect()))",
            "log scale in prose": "#figure(rect(), caption: [Log scale (base 2).])",
        }
        for name, source in cases.items():
            with self.subTest(name):
                self.assertEqual(check_figure.static_errors(source, palette), [])

    def test_figures_are_found_where_typst_places_them(self) -> None:
        source = (
            "= Title\n"
            "// #figure(rect()) <in-comment>\n"
            "Type `#figure(` first.\n"
            '#figure(box["a)" b)], caption: [Case :( here.]) <plain>\n'
            '#place(top, scope: "parent", float: true, figure(mf-plot(), caption: [B.]))\n'
            "#let later = figure(rect())\n"
            "#figure(\n  table(columns: 1, [A]),\n) <last>\n"
        )
        found = [(f.name, f.line, f.kind, f.full_width) for f in check_figure.find_figures(source, "ch", False)]
        self.assertEqual(
            found,
            [("ch-plain", 4, "schematic", False), ("ch-fig2", 5, "plot", True), ("ch-last", 7, "table", False)],
        )

    def run_gate(self, source: str, *flags: str) -> tuple[int, dict[str, str], str]:
        """Exit status, report by figure label, and the whole output."""
        BUILD.mkdir(parents=True, exist_ok=True)
        path = BUILD / "case.typ"
        path.write_text(source, encoding="utf-8")
        command = [sys.executable, check_figure.__file__, str(path), "--out-dir", str(BUILD), *flags]
        run = subprocess.run(command, capture_output=True, text=True)
        output = run.stdout + run.stderr
        blocks = re.split(r"^(?=PASS|FAIL)", run.stdout, flags=re.M)[1:]
        return run.returncode, {re.search(r"case-([\w-]+)", b).group(1): b for b in blocks}, output

    def test_rendered_figures(self) -> None:
        status, reports, output = self.run_gate(
            "\n\n".join(source for source, _ in RENDERS.values()) + "\n", "--allow-tall-plot"
        )
        self.assertEqual(status, 1, output)
        self.assertEqual(list(reports), list(RENDERS), output)
        for name, (_, message) in RENDERS.items():
            with self.subTest(name):
                if message is None:
                    self.assertTrue(reports[name].startswith("PASS"), reports[name])
                else:
                    self.assertTrue(reports[name].startswith("FAIL"), reports[name])
                    self.assertIn(message, reports[name])
                    self.assertEqual(reports[name].count("    - "), 1, reports[name])

        width, _ = check_figure.png_size(BUILD / "case-nodes.png")
        self.assertAlmostEqual(width / 300, check_figure.COLUMN_WIDTH_IN, delta=0.01)

    def test_a_clean_file_exits_zero(self) -> None:
        status, _, output = self.run_gate(RENDERS["nodes"][0] + "\n")
        self.assertEqual(status, 0, output)

    def test_a_tall_table_needs_the_flag(self) -> None:
        status, reports, output = self.run_gate(RENDERS["tall-table"][0] + "\n")
        self.assertEqual(status, 1, output)
        self.assertIn("limit 0.28", reports["tall-table"])


# ---------------------------------------------------------------------------
# Planning files
# ---------------------------------------------------------------------------

LEAF_ID = r"(?:\d+|[A-Z])\.\d+"
BIB_ENTRY_RE = re.compile(r"^% (READ|METADATA|UNVERIFIED)\b[^\n]*\n(?:%[^\n]*\n)*@(\w+)\{([^,\s]+),\n(.*?)^\}", re.S | re.M)


@dataclass
class State:
    syllabus: dict
    weights: dict
    ledger: dict
    opinions: dict
    bib: str
    audit: str
    bench_skill: str
    texts: dict[str, str]  # every planning file as text, by repository path

    @classmethod
    def load(cls) -> State:
        paths = [
            "AGENTS.md",
            "state/syllabus_v2.json",
            "state/dependency_weights.yaml",
            "state/continuity_ledger.json",
            "state/opinions.yaml",
            "state/v1_wikipedia_audit.md",
            ".agents/skills/bench-runner/SKILL.md",
            "book/references.bib",
        ]
        t = {p: (ROOT / p).read_text(encoding="utf-8") for p in paths}
        return cls(
            syllabus=json.loads(t[paths[1]]),
            weights=yaml.safe_load(t[paths[2]]),
            ledger=json.loads(t[paths[3]]),
            opinions=yaml.safe_load(t[paths[4]]),
            bib=t[paths[7]],
            audit=t[paths[5]],
            bench_skill=t[paths[6]],
            texts=t,
        )


def as_list(value: object) -> list:
    return value if isinstance(value, list) else [value]


def repeated(values: list) -> list:
    return sorted(v for v, n in Counter(values).items() if n > 1)


def differ(what: str, left: object, right: object) -> Iterator[str]:
    if left != right:
        if isinstance(left, (set, frozenset)):
            left, right = sorted(left - right), sorted(right - left)
        yield f"{what}: {left} against {right}"


def outline_errors(s: State) -> Iterator[str]:
    """Ids, budgets and totals inside the syllabus."""
    chapters, totals = s.syllabus["chapters"], s.syllabus["totals"]
    leaves = [leaf for c in chapters for leaf in c["leaves"]]
    figures = [f for leaf in leaves for f in leaf["figures"]]
    for what, values in {
        "chapter id": [c["id"] for c in chapters],
        "leaf id": [leaf["id"] for leaf in leaves],
        "leaf label": [leaf["label"] for leaf in leaves],
        "figure id": [f["id"] for f in figures],
        "benchmark id": [b["id"] for b in s.syllabus["benchmarks"]],
        "source id": [r["id"] for r in s.syllabus["source_registry"]],
        "opinion id": [o["id"] for o in s.opinions["opinions"]],
    }.items():
        yield from (f"{what} {v} is repeated" for v in repeated(values))

    numbers = [c["id"] for c in chapters if c["id"].isdigit()]
    yield from differ("chapter order", numbers, [str(n) for n in range(1, len(numbers) + 1)])
    for c in chapters:
        prefix = c["id"].zfill(2) if c["id"].isdigit() else c["id"]
        if not Path(c["file"]).name.startswith(prefix + "-"):
            yield f"chapter {c['id']} is in {c['file']}"
        yield from differ(
            f"chapter {c['id']} leaf ids",
            [leaf["id"] for leaf in c["leaves"]],
            [f"{c['id']}.{n}" for n in range(1, len(c["leaves"]) + 1)],
        )
        yield from differ(f"chapter {c['id']} words", c["target_words"], sum(leaf["target_words"] for leaf in c["leaves"]))
        if abs(c["est_pages"] - sum(leaf["est_pages"] for leaf in c["leaves"])) > 0.06:
            yield f"chapter {c['id']} pages do not match its leaves"

    words = sum(c["target_words"] for c in chapters)
    yield from differ("prose words", totals["prose_words"], words)
    if words > totals["prose_words_ceiling"]:
        yield f"{words} words exceed the ceiling of {totals['prose_words_ceiling']}"
    pages = sum(leaf["est_pages"] for leaf in leaves) + sum(s.syllabus["page_model"]["excluded_from_leaf_pages"].values())
    low, high = totals["est_pages_range"]
    if abs(totals["est_pages"] - pages) > 0.06 or not low <= pages <= high:
        yield f"total pages {totals['est_pages']} against a computed {pages:.2f} and a range of {low} to {high}"
    yield from differ("leaf count", totals["leaves"], len(leaves))
    kinds = Counter(f["kind"] for f in figures)
    for kind in ("plot", "schematic", "table", "listing", "capture"):
        yield from differ(f"{kind} count", totals[kind + "s"], kinds[kind])
    dual = sum(f["kind"] == "plot" and len(f["hosts"]) == 2 for f in figures)
    yield from differ("dual-host plot count", totals["dual_host_plots"], dual)


def evidence_errors(s: State) -> Iterator[str]:
    """Benchmarks against leaves, plots, hosts and the bench-runner skill."""
    leaves = {leaf["id"]: leaf for c in s.syllabus["chapters"] for leaf in c["leaves"]}
    benches = {b["id"]: b for b in s.syllabus["benchmarks"]}
    declared = {(b, leaf_id) for leaf_id, leaf in leaves.items() for b in leaf["benchmarks"]}
    yield from differ("benchmark used_by", {(b["id"], i) for b in benches.values() for i in b["used_by"]}, declared)

    plots = {f["id"]: (f, i) for i, leaf in leaves.items() for f in leaf["figures"] if f["kind"] == "plot"}
    yield from differ(
        "benchmark plots",
        {(b["id"], p) for b in benches.values() for p in b["plots"]},
        {(f["benchmark"], p) for p, (f, _) in plots.items()},
    )
    for p, (f, leaf_id) in plots.items():
        bench = benches.get(f["benchmark"])
        if bench is None or f["benchmark"] not in leaves[leaf_id]["benchmarks"]:
            yield f"plot {p} in leaf {leaf_id} uses {f['benchmark']}, which the leaf does not list"
        elif not set(f["hosts"]) <= set(bench["hosts"]):
            yield f"plot {p} needs hosts that {bench['id']} does not run on"
    for b in benches.values():
        expected = [f"artifacts/{h}/{b['id']}.summary.csv" for h in b["hosts"]]
        yield from differ(f"{b['id']} results", b["results"], expected)
        yield from differ(f"{b['id']} status hosts", set(b["status"]), set(b["hosts"]))
        yield from (f"{b['id']} runs on unknown host {h}" for h in b["hosts"] if h not in s.ledger["testbeds"])
    table = re.findall(r"^\| `([\w-]+)` \|", s.bench_skill, re.M)
    yield from differ("benchmark ids in bench-runner", set(table), set(benches))


def source_errors(s: State) -> Iterator[str]:
    """Citations against the registry, and the registry against the bibliography."""
    registry = {r["id"]: r for r in s.syllabus["source_registry"]}
    cited = {k for c in s.syllabus["chapters"] for leaf in c["leaves"] for k in leaf["primary_sources"]}
    yield from differ("cited sources against the registry", cited, set(registry))
    entries = {key: (status, body) for status, _, key, body in BIB_ENTRY_RE.findall(s.bib)}
    keys = re.findall(r"^@\w+\{([^,\s]+),", s.bib, re.M)
    yield from (f"bibliography key {k} is repeated" for k in repeated(keys))
    yield from differ("bibliography keys against the registry", set(keys), set(registry))
    yield from (f"bibliography entry {k} has no status comment" for k in keys if k not in entries)
    for key, (status, body) in entries.items():
        names = set(re.findall(r"^  (\w+) +=", body, re.M))
        if not {"title", "author"} <= names or not names & {"doi", "url"}:
            yield f"bibliography entry {key} lacks a title, an author, or a locator"
        eprint = re.search(r"eprint +=\s*\{([\d.]+)\}", body)
        planned = re.search(r"arXiv:([\d.]+)", registry.get(key, {}).get("locator", ""))
        if planned and (eprint is None or eprint.group(1) != planned.group(1)):
            yield f"bibliography entry {key} does not carry arXiv:{planned.group(1)}"


def opinion_errors(s: State) -> Iterator[str]:
    chapter_of = {leaf["id"]: c for c in s.syllabus["chapters"] for leaf in c["leaves"]}
    leaves = {leaf["id"]: leaf for c in s.syllabus["chapters"] for leaf in c["leaves"]}
    opinions = s.opinions["opinions"]
    yield from differ(
        "opinion leaves",
        {(o["id"], i) for o in opinions for i in as_list(o["leaf_id"])},
        {(name, i) for i, leaf in leaves.items() for name in leaf["opinions"]},
    )
    for o in opinions:
        if o["status"] != "approved":
            yield f"opinion {o['id']} is {o['status']}"
        for i in as_list(o["leaf_id"]):
            if i in leaves:
                yield from differ(f"opinion {o['id']} chapter", o["chapter"], Path(chapter_of[i]["file"]).stem)
                yield from differ(f"opinion {o['id']} tier", o["tier"], leaves[i]["tier"])


def dependency_errors(s: State) -> Iterator[str]:
    leaves = {leaf["id"]: leaf for c in s.syllabus["chapters"] for leaf in c["leaves"]}
    order = {leaf_id: n for n, leaf_id in enumerate(leaves)}
    rows = {row["id"]: row for row in s.weights["subsections"]}
    first, last = map(int, re.findall(r"\d+", s.weights["scope"]))
    scope = {i for i in leaves if i.split(".")[0].isdigit() and first <= int(i.split(".")[0]) <= last}
    yield from differ("weighted leaves", set(rows), scope)
    yield from differ("weighted leaf order", list(rows), [i for i in leaves if i in rows])
    edges = set()
    for i, row in rows.items():
        for name in ("title", "tier", "target_words"):
            if i in leaves:
                yield from differ(f"weight {i} {name}", row[name], leaves[i][name])
        for consumer in row["downstream_consumers"]:
            edges.add((i, consumer["id"]))
            if order.get(consumer["id"], -1) <= order.get(i, -1):
                yield f"leaf {i} feeds {consumer['id']}, which is missing or comes earlier"
    index = s.weights["reverse_index"]
    for i, row in index.items():
        yield from differ(f"reverse index {i} title", row["title"], leaves.get(i, {}).get("title"))
    yield from differ(
        "reverse index",
        {(source, i) for i, row in index.items() for source in row["needs"]},
        {edge for edge in edges if edge[1] in index},
    )
    indexed = {i.split(".")[0] for i in index}
    yield from differ("reverse index coverage", set(index), {i for i in leaves if i.split(".")[0] in indexed})
    for tier, total in s.weights["tier_totals"].items():
        members = [row for row in rows.values() if row["tier"] == int(tier)]
        yield from differ(f"tier {tier} leaves", total["leaves"], len(members))
        yield from differ(f"tier {tier} words", total["target_words"], sum(row["target_words"] for row in members))


def ledger_errors(s: State) -> Iterator[str]:
    leaves = {leaf["id"] for c in s.syllabus["chapters"] for leaf in c["leaves"]}
    for a in s.ledger["code_artifacts"]:
        yield from (f"artifact {a['name']} is used in unknown leaf {i}" for i in a["used_in"] if i not in leaves)
    planned = [(c["id"], c["title"], c["target_words"], [x["id"] for x in c["leaves"]]) for c in s.syllabus["chapters"]]
    tracked = [(c["id"], c["title"], c["target_words"], list(c["leaves"])) for c in s.ledger["completion"]["chapters"]]
    yield from differ("completion chapters", tracked, planned)


def text_reference_errors(s: State) -> Iterator[str]:
    """Leaf ids written in prose, and the leaf column of the audit."""
    leaves = {leaf["id"] for c in s.syllabus["chapters"] for leaf in c["leaves"]}
    mention = rf"\b[Ll]ea(?:f|ves) ({LEAF_ID}(?:(?:, | and |, and ){LEAF_ID})*)(?! percent|%)\b"
    rows = [[cell.strip() for cell in line.strip("|").split("|")] for line in s.audit.splitlines() if line.startswith("|")]
    header = next(i for i, row in enumerate(rows) if row[-1] == "Leaf")
    mapped = 0
    for row in rows[header + 2 :]:
        if len(row) != len(rows[header]):
            break
        ids = re.findall(LEAF_ID, row[-1])
        mapped += bool(ids)
        yield from (f"audit row {row[0]} names unknown leaf {i}" for i in ids if i not in leaves)
    if not mapped:
        yield "the audit maps no passage to a leaf"
    for path, text in s.texts.items():
        for run in re.findall(mention, text):
            yield from (f"{path} names unknown leaf {i}" for i in re.findall(LEAF_ID, run) if i not in leaves)


def walk(address: int, page_bits: int, index_bits: int, levels: int) -> list[int]:
    """Page-table indices, root first."""
    shifts = [page_bits + index_bits * n for n in reversed(range(levels))]
    return [address >> shift & (1 << index_bits) - 1 for shift in shifts]


def address_errors(s: State) -> Iterator[str]:
    """Recompute every index of the running address from the two addresses alone."""
    r = s.ledger["running_address"]
    virtual, physical = int(r["virtual"], 16), int(r["physical"], 16)
    # A 48-bit address with 16 KiB pages splits 1 + 11 + 11 + 11 + 14, so the root index has one bit.
    for name, page_bits, index_bits in (("page_4k", 12, 9), ("page_16k", 14, 11)):
        page, mask = r[name], (1 << page_bits) - 1
        yield from differ(f"{name} walk", list(page["table_indices"].values()), walk(virtual, page_bits, index_bits, 4))
        yield from differ(f"{name} offset", int(page["page_offset"], 16), virtual & mask)
        yield from differ(f"{name} physical offset", physical & mask, virtual & mask)
        yield from differ(f"{name} page number", int(page["virtual_page_number"], 16), virtual >> page_bits)
        yield from differ(f"{name} frame", int(page["physical_frame"], 16), physical >> page_bits)
    yield from differ("line base", int(r["line_base"], 16), physical & ~63)
    for sets in (64, 256):
        cache = r[f"cache_{sets}_sets"]
        line, offset = divmod(physical, 64)
        found = (int(cache["tag"], 16), cache["set"], cache["offset"])
        yield from differ(f"{sets}-set split", found, (line // sets, line % sets, offset))
    for path, text in s.texts.items():
        for other in set(re.findall(rf"{r['virtual'][:6]}[0-9A-Fa-f]{{8}}\b", text)) - {r["virtual"]}:
            yield f"{path} still uses virtual address {other}"


CHECKS: list[Callable[[State], Iterator[str]]] = [
    outline_errors,
    evidence_errors,
    source_errors,
    opinion_errors,
    dependency_errors,
    ledger_errors,
    text_reference_errors,
    address_errors,
]


def state_errors(s: State) -> list[str]:
    return [error for check in CHECKS for error in check(s)]


class StateTest(unittest.TestCase):
    def test_planning_files_agree(self) -> None:
        state = State.load()
        for check in CHECKS:
            with self.subTest(check.__name__):
                self.assertEqual(list(check(state)), [])

    def test_gate_one_settings(self) -> None:
        syllabus = State.load().syllabus
        body = syllabus["page_model"]["body_type"]
        figure = check_figure.Figure("a", 1, "#figure(rect())", False, "schematic")
        wrapper = check_figure.wrap(figure, "", "/x.typ")
        self.assertEqual(syllabus["gate"], "gate_2_approved")
        self.assertEqual((body["size_pt"], body["leading_em"]), (10.2, 0.56))
        self.assertIn(f"size: {body['size_pt']}pt", wrapper)
        self.assertIn(f"leading: {body['leading_em']}em", wrapper)

    def test_typst_reads_the_bibliography(self) -> None:
        BUILD.mkdir(parents=True, exist_ok=True)
        page = BUILD / "bibliography.typ"
        page.write_text('#bibliography("/book/references.bib", full: true)\n', encoding="utf-8")
        run = subprocess.run(
            [TYPST, "compile", "--root", str(ROOT), str(page), str(page.with_suffix(".pdf"))], capture_output=True, text=True
        )
        self.assertEqual((run.returncode, run.stderr), (0, ""))


class StateFaultTest(unittest.TestCase):
    def test_each_broken_link_is_reported(self) -> None:
        def leaf(s: State, leaf_id: str) -> dict:
            return next(x for c in s.syllabus["chapters"] for x in c["leaves"] if x["id"] == leaf_id)

        def swap_chapters(s: State) -> None:
            c = s.syllabus["chapters"]
            c[3], c[4] = c[4], c[3]

        def retire(s: State) -> None:
            running = int(s.ledger["running_address"]["virtual"], 16)
            s.texts["AGENTS.md"] += f"0x{running - 0x1000:X}"

        def edit(attribute: str, old: str, new: str) -> Callable[[State], None]:
            def apply(s: State) -> None:
                text = getattr(s, attribute)
                assert old in text, old
                setattr(s, attribute, text.replace(old, new, 1))

            return apply

        plot_leaf = next(x["id"] for c in State.load().syllabus["chapters"] for x in c["leaves"] if x["benchmarks"])
        faults: dict[str, tuple[Callable[[State], object], str]] = {
            "chapters swapped back": (swap_chapters, "chapter order"),
            "leaf over budget": (lambda s: leaf(s, "1.1").update(target_words=9000), "words"),
            "leaf drops its benchmark": (lambda s: leaf(s, plot_leaf)["benchmarks"].clear(), "used_by"),
            "plot renamed": (lambda s: s.syllabus["benchmarks"][0]["plots"].append("plt-none"), "benchmark plots"),
            "unknown source cited": (lambda s: leaf(s, "1.1")["primary_sources"].append("nobody-1999"), "nobody-1999"),
            "source dropped from the registry": (lambda s: s.syllabus["source_registry"].pop(), "bibliography keys"),
            "bibliography key renamed": (edit("bib", "@article{", "@article{x-"), "bibliography keys"),
            "bibliography status removed": (edit("bib", "% READ: version 1, Table 1.", "% Version 1, Table 1."), "status comment"),
            "arXiv id mistyped": (edit("bib", "{2409.14317}", "{2409.14371}"), "arXiv:2409.14317"),
            "opinion not approved": (lambda s: s.opinions["opinions"][0].update(status="revise"), "is revise"),
            "opinion in the wrong leaf": (lambda s: s.opinions["opinions"][0].update(leaf_id="5.1"), "opinion leaves"),
            "opinion in the wrong chapter": (lambda s: s.opinions["opinions"][0].update(chapter="05-x"), "chapter"),
            "consumer points backward": (
                lambda s: s.weights["subsections"][-1]["downstream_consumers"].append({"id": "2.1", "needs": "x"}),
                "comes earlier",
            ),
            "reverse index entry lost": (
                lambda s: next(iter(s.weights["reverse_index"].values()))["needs"].pop(),
                "reverse index",
            ),
            "artifact used in a missing leaf": (lambda s: s.ledger["code_artifacts"][0]["used_in"].append("99.1"), "99.1"),
            "completion list out of order": (lambda s: s.ledger["completion"]["chapters"].reverse(), "completion"),
            "audit leaf missing": (edit("audit", "| 1.1, 1.2 |", "| 1.1, 1.9 |"), "unknown leaf 1.9"),
            "walk index mistyped": (
                lambda s: s.ledger["running_address"]["page_16k"]["table_indices"].update(level_2=562),
                "page_16k walk",
            ),
            "retired address": (retire, "still uses virtual address"),
            "benchmark missing from the skill": (edit("bench_skill", "| `b1-", "| `b0-"), "bench-runner"),
        }
        clean = State.load()
        for name, (break_it, message) in faults.items():
            with self.subTest(name):
                state = copy.deepcopy(clean)
                break_it(state)
                self.assertIn(message, "\n".join(state_errors(state)))


if __name__ == "__main__":
    unittest.main()
