# What Every Programmer Needs to Know About Memory (2026)

**Author:** knmn2000  
**Status:** Version 2.2 (70 pages · 42,161 words · 122 figures, tables, and listings)  
**Read online:** [GitHub Pages Web Edition](https://knmn2000.github.io/what-every-programmer-needs-to-know-about-memory-2026/) *(interactive reading progress tracker, chapter map, live search, and `b1`–`b18` benchmark checklist)*  
**Download PDF:** [`docs/memory-2026-v2.2.pdf`](docs/memory-2026-v2.2.pdf) · [GitHub Release `v2.2`](https://github.com/knmn2000/what-every-programmer-needs-to-know-about-memory-2026/releases/tag/v2.2)  
**Licenses:** [`CC BY-SA 4.0`](LICENSE-TEXT) for prose and figures · [`MIT`](LICENSE-CODE) for code listings, benchmarks, scripts, and tooling

This repository contains two deliverables built together:

1. **An empirical 2026 systems monograph in Typst** (`book/`, `benchmarks/`, `artifacts/`), expanding the frozen 35-page v1.0 draft into a complete 12-chapter + 2-appendix monograph backed by portable C11 microbenchmarks, CSV-driven plots (`book/memfig.typ`), verified primary-source BibTeX citations (`book/references.bib`), live measurements from Host A (Apple M3 Pro), and published primary-source studies for x86-64, Linux kernel subsystems, discrete GPUs, NUMA, CXL, and hardware memory security.
2. **A reusable Multi-Agent Monograph & Textbook Engine** (`.agents/skills/`, `state/`, `tools/*.py`) with deterministic cadence/anti-slop linting, 300 DPI figure verification, cross-file state validation, and strict copyright / clean-room hygiene.

---

## Version 2.2 Chapters

| # | Chapter | Source | Words | Figures |
|---|---|---|---:|---:|
| 1 | Introduction | [`book/chapters/01-introduction.typ`](book/chapters/01-introduction.typ) | 1,900 | 1 |
| 2 | Main Memory | [`book/chapters/02-main-memory.typ`](book/chapters/02-main-memory.typ) | 2,008 | 4 |
| 3 | CPU Caches *(Host A `b1`–`b4`)* | [`book/chapters/03-cpu-caches.typ`](book/chapters/03-cpu-caches.typ) | 5,910 | 14 |
| 4 | Virtual Memory *(Host A `b5`)* | [`book/chapters/04-virtual-memory.typ`](book/chapters/04-virtual-memory.typ) | 4,167 | 8 |
| 5 | Instruction Caches, Frontend Stalls, and Code Layout | [`book/chapters/05-instruction-caches-frontend.typ`](book/chapters/05-instruction-caches-frontend.typ) | 3,261 | 6 |
| 6 | Multicore Coherence, Memory Ordering, and NUMA *(Host A `b6`, `b13`)* | [`book/chapters/06-multicore-coherence-ordering-numa.typ`](book/chapters/06-multicore-coherence-ordering-numa.typ) | 3,349 | 16 |
| 7 | The Operating System and Storage Boundary | [`book/chapters/07-os-and-storage-boundary.typ`](book/chapters/07-os-and-storage-boundary.typ) | 2,811 | 7 |
| 8 | GPU and Accelerator Memory | [`book/chapters/08-gpu-and-accelerator-memory.typ`](book/chapters/08-gpu-and-accelerator-memory.typ) | 2,492 | 6 |
| 9 | Compiler Aliasing, Auto-Vectorization, and Language Memory Layouts | [`book/chapters/09-compiler-aliasing-language-layouts.typ`](book/chapters/09-compiler-aliasing-language-layouts.typ) | 3,089 | 11 |
| 10 | What Programmers Can Do *(Host A `b16`–`b18` + GPU Case 4)* | [`book/chapters/10-what-programmers-can-do.typ`](book/chapters/10-what-programmers-can-do.typ) | 6,706 | 27 |
| 11 | Memory Performance Tools | [`book/chapters/11-memory-performance-tools.typ`](book/chapters/11-memory-performance-tools.typ) | 2,900 | 13 |
| 12 | Hardware Security, Virtualization, and Emerging Memory Tiers | [`book/chapters/12-security-virtualization-emerging-tiers.typ`](book/chapters/12-security-virtualization-emerging-tiers.typ) | 2,347 | 5 |
| A | Testbeds and Method | [`book/chapters/A-testbeds-and-method.typ`](book/chapters/A-testbeds-and-method.typ) | 888 | 2 |
| B | Cross-Vendor Events and Tools | [`book/chapters/B-cross-vendor-tools.typ`](book/chapters/B-cross-vendor-tools.typ) | 333 | 2 |
| | **Total** | **12 chapters + 2 appendices (70 pages)** | **42,161** | **122** |

---

## Building and Verifying

With Typst (`0.13+`, installed on `PATH` or at `~/.local/bin/typst`) and Python 3:

```bash
mkdir -p book/build

# Compile the full Version 2.2 PDF (all 12 chapters + Appendices A-B + References + Index)
typst compile --root . book/main.typ book/build/memory-2026-v2.2.pdf

# Build the GitHub Pages HTML web edition (`docs/index.html`, `styles.css`, `app.js`, and SVGs in `docs/figures/`)
python3 tools/build_web.py

# Run prose, anti-slop, figure, and cross-file state gates across all 14 files
python3 tools/slop_linter.py --with-detect --strict-ungrounded --strict-style \
  book/chapters/0*.typ book/chapters/1*.typ book/chapters/A-*.typ book/chapters/B-*.typ
python3 tools/check_prose.py \
  book/chapters/0*.typ book/chapters/1*.typ book/chapters/A-*.typ book/chapters/B-*.typ
python3 tools/check_figure.py --allow-tall-plot \
  book/chapters/0*.typ book/chapters/1*.typ book/chapters/A-*.typ book/chapters/B-*.typ
python3 tools/test_gates.py
```

---

## Running the Microbenchmarks (`benchmarks/`)

```bash
cd benchmarks
make strict      # compiles b1-b6, b13, b16-b18 with -Wall -Wextra -Werror (gcc, clang, arm64)
./run_host_a.sh  # Apple Silicon macOS runner
./run_host_b.sh  # Hybrid Intel Linux runner (single-threaded pinning; see Appendix A)
```

Live Host A (Apple M3 Pro) summary CSVs and environment records for `b1`–`b6`, `b13`, and `b16`–`b18` live under [`artifacts/host_a/`](artifacts/host_a/), alongside deterministic compiler and profiler captures in [`artifacts/captures/`](artifacts/captures/).

---

## Licensing and Attributions

- **Prose and figures (`LICENSE-TEXT`):** Licensed under **Creative Commons Attribution-ShareAlike 4.0 International (`CC BY-SA 4.0`)**.
- **Code, benchmarks, scripts, and tooling (`LICENSE-CODE`):** Licensed under the **MIT License (`MIT`)**.
- **Third-party sources & clean-room policy:** Primary hardware manuals and peer-reviewed papers are cited via [`book/references.bib`](book/references.bib). Public-domain explanations from Denis Bakhvalov's *Performance Analysis and Tuning on Modern CPUs* (`CC0 1.0`, `github.com/dendibakh/perf-book`) are adapted into our monograph's voice and credited by courtesy. All-Rights-Reserved works are processed strictly through a two-agent clean-room factual boundary with zero reused text, analogies, or figures.
- **Bundled `avoid-ai-writing` skill (`.agents/skills/avoid-ai-writing/`):** Authored by Conor Bronsdon (`https://github.com/conorbronsdon/avoid-ai-writing`), included under the MIT License (see [`.agents/skills/avoid-ai-writing/LICENSE`](.agents/skills/avoid-ai-writing/LICENSE) and [`NOTICE.md`](NOTICE.md)).
