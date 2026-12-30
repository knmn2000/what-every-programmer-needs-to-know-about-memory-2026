# What Every Programmer Needs to Know About Memory (2026)

**Author:** Karan Mannan  
**Status:** Version 2.0 in progress (Gate 1 locked; Gate 2 Chapter 3 calibration slice ready for review)  
**Licenses:** [`CC BY-SA 4.0`](LICENSE-TEXT) for prose and figures · [`MIT`](LICENSE-CODE) for code listings, benchmarks, scripts, and tooling

This repository contains two deliverables built together:

1. **An empirical 2026 systems monograph in Typst** (`book/`, `benchmarks/`, `artifacts/`), upgrading the frozen 35-page v1.0 draft into an ~88-page, 12-chapter + 2-appendix monograph backed by portable C11 microbenchmarks, CSV-driven plots (`book/memfig.typ`), primary-source BibTeX citations (`book/references.bib`), and live measurements from dual testbeds (Host A: Apple M3 Pro; Host B: Intel Core i7-14700K + RTX 5070 Ti).
2. **A reusable Multi-Agent Monograph & Textbook Engine** (`.agents/skills/`, `state/`, `tools/*.py`) with deterministic cadence/anti-slop linting, 300 DPI figure verification, cross-file state validation, and strict copyright / clean-room hygiene.

---

## Current Progress (3-Gate Rollout)

- **Gate 1 (Locked at `dbcbdbb`):** Full 12-chapter + 2-appendix syllabus ([`state/syllabus_v2.json`](state/syllabus_v2.json), 56 leaves, 54,000-word ceiling), 34 approved practitioner stances ([`state/opinions.yaml`](state/opinions.yaml)), continuity spine ([`state/continuity_ledger.json`](state/continuity_ledger.json)), monochrome-plus-one-accent visual library ([`book/memfig.typ`](book/memfig.typ)), primary-source BibTeX ([`book/references.bib`](book/references.bib)), and automated gates ([`tools/slop_linter.py`](tools/slop_linter.py), [`tools/check_figure.py`](tools/check_figure.py), [`tools/test_gates.py`](tools/test_gates.py)).
- **Gate 2 (Current — Chapter 3 Calibration Slice):**
  - Rebuilt [`book/chapters/03-cpu-caches.typ`](book/chapters/03-cpu-caches.typ) (`5,932` words, 15 figures/plots/tables/listings, standalone 10-page preview via [`book/ch03-preview.typ`](book/ch03-preview.typ)).
  - Built portable C11 cache benchmarks `b1`–`b4` ([`benchmarks/`](benchmarks/)) and collected Host A (Apple M3 Pro P-core) CSV datasets ([`artifacts/host_a/`](artifacts/host_a/)). Host A E-core AC-idle rerun and offline Host B native Linux runs (`benchmarks/run_host_b.sh`) remain honestly marked pending.
  - Integrated verified CC0 1.0 explanations from Denis Bakhvalov's *Performance Analysis and Tuning on Modern CPUs* (2nd ed., 2024) and clean-room mechanism briefs from Sergey Slotin's *Algorithms for Modern Hardware*.
  - Verified clean across `slop_linter.py --with-detect --strict-ungrounded --strict-style`, `check_figure.py` (15/15 PASS), and `test_gates.py` (18/18 OK).
- **Gate 3 (Pending Gate 2 approval):** Rebuild Chapters 1–2, 4–12, and Appendices A–B into the unified v2.0 monograph in [`book/main.typ`](book/main.typ) (Chapters 1–2 and 4–9 currently remain at the frozen v1.0 baseline until Gate 2 opens).

---

## Building and Verifying

With Typst (`0.13+`, installed on `PATH` or at `~/.local/bin/typst`) and Python 3:

```bash
mkdir -p book/build

# Compile the v2.0 Gate 2 Chapter 3 standalone preview PDF
typst compile --root . book/ch03-preview.typ book/build/ch03-preview.pdf

# Run prose, anti-slop, figure, and cross-file state gates
python3 tools/slop_linter.py --with-detect --strict-ungrounded --strict-style book/chapters/03-cpu-caches.typ
python3 tools/check_figure.py book/chapters/03-cpu-caches.typ
python3 tools/test_gates.py
```

---

## Running the Microbenchmarks (`benchmarks/`)

```bash
cd benchmarks
make strict   # builds b1-b4 with strict C11 warnings
./run_host_a.sh   # Apple Silicon macOS runner
./run_host_b.sh   # Native Linux x86-64 runner (Intel Core i7-14700K)
```

---

## Licensing and Attributions

- **Prose and figures (`LICENSE-TEXT`):** Licensed under **Creative Commons Attribution-ShareAlike 4.0 International (`CC BY-SA 4.0`)**.
- **Code, benchmarks, scripts, and tooling (`LICENSE-CODE`):** Licensed under the **MIT License (`MIT`)**.
- **Third-party sources & clean-room policy:** Primary hardware manuals and peer-reviewed papers are cited via [`book/references.bib`](book/references.bib). Public-domain explanations from Denis Bakhvalov's *Performance Analysis and Tuning on Modern CPUs* (`CC0 1.0`, `github.com/dendibakh/perf-book`) are adapted into our monograph's voice and credited by courtesy. All-Rights-Reserved works are processed strictly through a two-agent clean-room factual boundary with zero reused text, analogies, or figures.
- **Bundled `avoid-ai-writing` skill (`.agents/skills/avoid-ai-writing/`):** Authored by Conor Bronsdon (`https://github.com/conorbronsdon/avoid-ai-writing`), included under the MIT License (see [`.agents/skills/avoid-ai-writing/LICENSE`](.agents/skills/avoid-ai-writing/LICENSE) and [`NOTICE.md`](.agents/skills/avoid-ai-writing/NOTICE.md)).
