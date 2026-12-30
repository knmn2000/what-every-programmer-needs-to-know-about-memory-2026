# What Every Programmer Needs to Know About Memory (2026)

**Author:** Karan Mannan  
**Status:** Version 2.0 Phase 3 in progress (Gate 1 & Gate 2 approved; Chapters 1–9 complete and stitched end-to-end)  
**Licenses:** [`CC BY-SA 4.0`](LICENSE-TEXT) for prose and figures · [`MIT`](LICENSE-CODE) for code listings, benchmarks, scripts, and tooling

This repository contains two deliverables built together:

1. **An empirical 2026 systems monograph in Typst** (`book/`, `benchmarks/`, `artifacts/`), upgrading the frozen 35-page v1.0 draft into an ~88-page, 12-chapter + 2-appendix monograph backed by portable C11 microbenchmarks, CSV-driven plots (`book/memfig.typ`), primary-source BibTeX citations (`book/references.bib`), live measurements from Host A (Apple M3 Pro), and verified published primary-source studies for x86-64, Linux kernel subsystems, discrete GPUs, NUMA, CXL, and hardware memory security.
2. **A reusable Multi-Agent Monograph & Textbook Engine** (`.agents/skills/`, `state/`, `tools/*.py`) with deterministic cadence/anti-slop linting, 300 DPI figure verification, cross-file state validation, and strict copyright / clean-room hygiene.

---

## Current Progress (3-Gate Rollout)

- **Gate 1 (Locked at `dbcbdbb`):** Full 12-chapter + 2-appendix syllabus ([`state/syllabus_v2.json`](state/syllabus_v2.json), 56 leaves, 54,000-word ceiling), 34 approved practitioner stances ([`state/opinions.yaml`](state/opinions.yaml)), continuity spine ([`state/continuity_ledger.json`](state/continuity_ledger.json)), monochrome-plus-one-accent visual library ([`book/memfig.typ`](book/memfig.typ)), primary-source BibTeX ([`book/references.bib`](book/references.bib)), and automated gates ([`tools/slop_linter.py`](tools/slop_linter.py), [`tools/check_figure.py`](tools/check_figure.py), [`tools/test_gates.py`](tools/test_gates.py)).
- **Gate 2 (Approved):** Chapter 3 calibration slice ([`book/chapters/03-cpu-caches.typ`](book/chapters/03-cpu-caches.typ), `5,921` words, 15 verified figures/plots/tables/listings) plus Host A (Apple M3 Pro) `b1`–`b4` CSV datasets ([`artifacts/host_a/`](artifacts/host_a/)). Host B (Windows + WSL2 only) retired as a required live testbed; `benchmarks/run_host_b.sh` remains shipped for native Linux readers.
- **Phase 3 (In Progress — Full 12-Chapter Rollout):**
  - **Completed & Stitched End-to-End ([`book/v2-preview.typ`](book/v2-preview.typ), 38 pages):**
    - Chapter 1 — Introduction ([`book/chapters/01-introduction.typ`](book/chapters/01-introduction.typ), `1,680` words, 1 figure)
    - Chapter 2 — Main Memory ([`book/chapters/02-main-memory.typ`](book/chapters/02-main-memory.typ), `1,838` words, 4 figures/tables)
    - Chapter 3 — CPU Caches ([`book/chapters/03-cpu-caches.typ`](book/chapters/03-cpu-caches.typ), `5,921` words, 15 figures/plots/tables/listings, Host A `b1`–`b4`)
    - Chapter 4 — Virtual Memory ([`book/chapters/04-virtual-memory.typ`](book/chapters/04-virtual-memory.typ), `3,351` words, 6 figures/tables/listings)
    - Chapter 5 — Instruction Caches, Frontend Stalls, and Code Layout ([`book/chapters/05-instruction-caches-frontend.typ`](book/chapters/05-instruction-caches-frontend.typ), `3,333` words, 6 figures/tables/listings)
    - Chapter 6 — Multicore Coherence, Memory Ordering, and NUMA ([`book/chapters/06-multicore-coherence-ordering-numa.typ`](book/chapters/06-multicore-coherence-ordering-numa.typ), `3,159` words, 14 figures/plots/tables/listings, Host A `b6` & `b13`)
    - Chapter 7 — The Operating System and Storage Boundary ([`book/chapters/07-os-and-storage-boundary.typ`](book/chapters/07-os-and-storage-boundary.typ), `2,753` words, 7 figures/tables/listings)
    - Chapter 8 — GPU and Accelerator Memory ([`book/chapters/08-gpu-and-accelerator-memory.typ`](book/chapters/08-gpu-and-accelerator-memory.typ), `2,217` words, 6 figures/tables)
    - Chapter 9 — Compiler Aliasing, Auto-Vectorization, and Language Memory Layouts ([`book/chapters/09-compiler-aliasing-language-layouts.typ`](book/chapters/09-compiler-aliasing-language-layouts.typ), `3,274` words, 10 figures/tables/listings)
  - **In Progress:** Chapters 10–12 and Appendices A–B (rebuilt chapter-by-chapter into `book/v2-preview.typ`, then migrated into [`book/main.typ`](book/main.typ) for Gate 3).

---

## Building and Verifying

With Typst (`0.13+`, installed on `PATH` or at `~/.local/bin/typst`) and Python 3:

```bash
mkdir -p book/build

# Compile the cumulative v2.0 preview PDF (Chapters 1-8 stitched end-to-end)
typst compile --root . book/v2-preview.typ book/build/v2-preview.pdf

# Run prose, anti-slop, figure, and cross-file state gates
python3 tools/slop_linter.py --with-detect --strict-ungrounded --strict-style \
  book/chapters/01-introduction.typ \
  book/chapters/02-main-memory.typ \
  book/chapters/03-cpu-caches.typ \
  book/chapters/04-virtual-memory.typ \
  book/chapters/05-instruction-caches-frontend.typ \
  book/chapters/06-multicore-coherence-ordering-numa.typ \
  book/chapters/07-os-and-storage-boundary.typ \
  book/chapters/08-gpu-and-accelerator-memory.typ
python3 tools/check_figure.py \
  book/chapters/01-introduction.typ \
  book/chapters/02-main-memory.typ \
  book/chapters/03-cpu-caches.typ \
  book/chapters/04-virtual-memory.typ \
  book/chapters/05-instruction-caches-frontend.typ \
  book/chapters/06-multicore-coherence-ordering-numa.typ \
  book/chapters/07-os-and-storage-boundary.typ \
  book/chapters/08-gpu-and-accelerator-memory.typ
python3 tools/test_gates.py
```

---

## Running the Microbenchmarks (`benchmarks/`)

```bash
cd benchmarks
make strict   # builds b1-b4, b6, b13, b16-b18 with strict C11 warnings
./run_host_a.sh   # Apple Silicon macOS runner
./run_host_b.sh   # Portable native Linux x86-64 runner
```

---

## Licensing and Attributions

- **Prose and figures (`LICENSE-TEXT`):** Licensed under **Creative Commons Attribution-ShareAlike 4.0 International (`CC BY-SA 4.0`)**.
- **Code, benchmarks, scripts, and tooling (`LICENSE-CODE`):** Licensed under the **MIT License (`MIT`)**.
- **Third-party sources & clean-room policy:** Primary hardware manuals and peer-reviewed papers are cited via [`book/references.bib`](book/references.bib). Public-domain explanations from Denis Bakhvalov's *Performance Analysis and Tuning on Modern CPUs* (`CC0 1.0`, `github.com/dendibakh/perf-book`) are adapted into our monograph's voice and credited by courtesy. All-Rights-Reserved works are processed strictly through a two-agent clean-room factual boundary with zero reused text, analogies, or figures.
- **Bundled `avoid-ai-writing` skill (`.agents/skills/avoid-ai-writing/`):** Authored by Conor Bronsdon (`https://github.com/conorbronsdon/avoid-ai-writing`), included under the MIT License (see [`.agents/skills/avoid-ai-writing/LICENSE`](.agents/skills/avoid-ai-writing/LICENSE) and [`NOTICE.md`](.agents/skills/avoid-ai-writing/NOTICE.md)).
