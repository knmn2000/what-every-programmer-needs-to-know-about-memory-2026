# AGENTS.md

Global rules for *What Every Programmer Needs to Know About Memory in 2026*, v2.0. The book is an empirical systems monograph of about 88 pages in two columns, built with Typst. Body text is 10.2pt with 0.56em leading, and prose stops at 54,000 words. This file holds invariants only. Procedures live in the skills.

## Gates

Work proceeds in three phases. Each one ends at a gate that only the human author can open.

| Gate | Covers | Before approval |
|---|---|---|
| 1 | Audit, skills, visual system, linters, syllabus, opinions | No chapter prose changes |
| 2 | CPU Caches chapter as a calibration slice | No other chapter changes |
| 3 | Remaining chapters, benchmarks, appendices, index | No release |

- Gate 1 and Gate 2 are approved. Work now runs toward Gate 3 (all chapters, benchmarks, appendices, bibliography, and index).
- Stop at Gate 3 and present the complete evidence. Passing linters does not open a gate.
- An opinion may be used only when its `status` in `state/opinions.yaml` is `approved`.
- Commit and push completed milestones to `origin main` (`github.com/knmn2000/what-every-programmer-needs-to-know-about-memory-2026`).

## Continuity spine

`state/continuity_ledger.json` is authoritative. These values never change:

- Virtual address `0x7F1234606A9C` maps to physical address `0x123456A9C`. It is the only running virtual address, for 4 KiB and 16 KiB pages alike.
- With 64 sets and 64-byte lines: tag `0x123456`, set 42, line offset 28. With 256 sets: tag `0x048D15`, set 170.
- 4 KiB walk: PML4 254, PDPT 72, PD 419, PT 6, offset `0xA9C`. 16 KiB walk: L0 0, L1 2033, L2 282, L3 385, offset `0x2A9C`.
- Apple Silicon has 64-byte L1d lines and a 128-byte coherence granule in L2 and the fabric. Index with 64 and pad with 128.
- Reference machine for estimates: 4 GHz, 75 ns DRAM, 60 GB/s sustained, 64-byte lines. The reference GPU has 3 TB/s of HBM.

The chapter order is fixed: 4 Virtual Memory, 5 Instruction Caches and Frontend, 11 Memory Performance Tools, 12 Security, Virtualization and Emerging Tiers. Files under `book/chapters/` that still carry v1.0 numbers are history.

Carry these code artifacts forward into the assembly, case-study and profiling chapters:

- `struct quote` becomes `struct compact`, with the `hot` and `cold` split
- `struct packed` becomes `struct padded`
- The `struct edge` arena
- `record`, `columns`, `rows`, `blocked`, `gather`, `prepare`
- `offer` and `take`, which grow into the single-producer ring

Extend an existing artifact before inventing a new one. `padded` also names a matrix row type inside `blocked`, so qualify it.

## Sources and clean room

- **No Wikipedia prose.** Do not adapt, paraphrase or translate it. `state/v1_wikipedia_audit.md` lists the v1.0 passages to rewrite.
- Ground facts in primary sources: Intel, AMD, Arm, Apple and JEDEC documents, Linux kernel documentation and man-pages, and peer-reviewed papers.
- Cite inline through BibTeX in `book/references.bib`. Its keys match `source_registry` in the syllabus. The comment above each entry gives its status. Only a `READ` entry may supply a number to prose. For `METADATA` and `UNVERIFIED`, open the document first, then change the status.
- Factual briefs carry mechanisms and numbers only, with no source phrasing, analogies or figure layouts. Draft with the source closed.
- Reference books that are All Rights Reserved never enter a drafting prompt.
- Internal paths such as `book/sources/*.yaml` and `state/*` never appear in the manuscript.
- `book/sources/*.yaml` is a v1.0 record. Do not add `adapt_prose` entries.

## Evidence

- Every number is one of three kinds, and the text says which: model arithmetic, measured on a named host, or published with a citation.
- Measured numbers trace to a CSV in `artifacts/`. Missing data is `PENDING`. Never estimate it.
- Host A (Apple M3 Pro, macOS) is the primary live hardware testbed. Host B (`knmn`, Intel i7-14700K + RTX 5070 Ti, Windows + WSL2 only, no native Linux) is retired as a required live testbed; x86-64, Linux kernel (`perf`, `mTHP`, `io_uring`), discrete GPU, NUMA, CXL, and hardware-security sections use verified published primary-source measurements and reference models, while `benchmarks/` remains portable C11 for readers. The development host is for smoke tests, and its numbers are never published.
- Profiler output is verbatim. Mark every cut with `[...]`.
- `KiB`, `MiB` and `GiB` are binary capacities. `KB`, `MB` and `GB` are decimal rates and device specifications.

## Drafting

- One leaf subsection of about 800 to 1,600 words per isolated agent context.
- Leaves follow the argument-driven craft rules in `systems-author`, followed by a whole-chapter seam and anti-slop pass once all leaves of a chapter are drafted.
- Length comes from scope and evidence. No padding, flag catalogs, header dumps or full `main()` listings. Harnesses stay in `benchmarks/`.
- No invented experiences, incidents or opinions.
- One writer per chapter file and per state file at a time.

## Agents and skills

- Never create `.agents/agents/` or any custom agent definition.
- Every `SKILL.md` has exactly two frontmatter fields, `name` and `description`.
- Cross context boundaries with built-in subagents or T3 `delegate_task`. Run at most two at once, with at most one doing heavy disk work.
- A delegated agent gets the leaf ID, the files to read, the files it may write, and its gate status.

### Load the skill that fits the task

| Task | Skill |
|---|---|
| Outline, budgets, tiers, mapping evidence to leaves, ledger | [`syllabus-architect`](.agents/skills/syllabus-architect/SKILL.md) |
| Benchmarks, CSVs, Host B harness, profiler captures | [`bench-runner`](.agents/skills/bench-runner/SKILL.md) |
| Schematics, bit fields, plots, code listings | [`neat-diagram`](.agents/skills/neat-diagram/SKILL.md) |
| Writing or revising chapter prose | [`systems-author`](.agents/skills/systems-author/SKILL.md) |

### Retired v1.0 skills

These remain on disk as history. Do not load them for v2.0 work, even when their descriptions match. Where they conflict with this file, this file wins.

| Retired | Use instead | Why |
|---|---|---|
| `textbook-architect` | `syllabus-architect` | Plans from `book/outline.yaml` |
| `textbook-harvester` | Primary-source briefs under the rules above | Collects prose for adaptation |
| `textbook-chapter-author` | `systems-author` | Drafts whole sections and rewards compression |
| `textbook-voice-judge` | Review against `systems-author` | Judges against v1.0 rules |

`avoid-ai-writing` stays available as an advisory detector through `tools/slop_linter.py --with-detect`. The `slop_linter.py` hard failures and the target voice in `systems-author` decide disagreements.

## State

| File | Role |
|---|---|
| `state/syllabus_v2.json` | Outline, budgets, evidence map |
| `state/dependency_weights.yaml` | Pacing tiers and downstream consumers |
| `state/continuity_ledger.json` | Running values, artifacts, completion |
| `state/opinions.yaml` | Stances and approval status |
| `state/v1_wikipedia_audit.md` | Passages that need a clean-room rewrite |
| `book/references.bib` | Primary bibliography, with verification notes |
| `book/outline.yaml`, `book/state/reader-baton.md` | Frozen v1.0 history |

## Toolchain

```bash
python3 tools/slop_linter.py book/chapters/<chapter>.typ    # chatter, cadence, code width
python3 tools/check_figure.py book/chapters/<chapter>.typ   # compile, size, palette, 300 DPI PNG
python3 tools/test_gates.py                                 # linter, figure gate, cross-references
~/.local/bin/typst compile book/main.typ book/build/memory-2026.pdf
```

Run `test_gates.py` after any change to `state/`, `book/references.bib` or either gate script.

- `book/memfig.typ` is the only figure library for v2.0. No shadows, pastel fills, `scale(` or `\resizebox`.
- `check_figure.py` reports ink that runs past the drawing's edge, but it cannot see two labels that collide. Open every rendered PNG.
- Code listings stay within 46 characters per line.
- `book/build/` is generated and ignored by git.
- Keep `tools/*.py` free of subject-specific assumptions. Subject matter belongs in `book/`, `state/` and the skills.
- **LaTeX portability.** The Master Directive names `memfig.sty`, `latexmk`, `biblatex` and `makeindex`. TeX Live is not installed here, so Typst is the build system. Keep citations in BibTeX and figure rules engine-neutral so a later port stays possible. The linters accept `.tex`, and `check_figure.py` runs static checks only on it.
- `tools/check_prose.py`, `tools/validate_sources.py` and `tools/compile_chapter_baton.py` belong to the v1.0 pipeline. `slop_linter.py --with-detect` imports from `check_prose.py`, so do not delete it.

## Licenses

Prose and figures are CC BY-SA 4.0 (`LICENSE-TEXT`). Code, scripts and tools are MIT (`LICENSE-CODE`).
