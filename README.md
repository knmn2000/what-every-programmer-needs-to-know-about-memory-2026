# What Every Programmer Needs to Know About Memory in 2026

**Author:** Karan Mannan  
**Version:** Version 1.0 (December 2026)  
**Licenses:** [`CC BY-SA 4.0`](LICENSE-TEXT) for prose and figures · [`MIT`](LICENSE-CODE) for code listings, scripts, and engine tooling

This repository contains two completed deliverables built together:

1. **A standalone 2026 systems research monograph in Typst** (`book/`), compiled to [35 two-column pages](book/build/memory-2026.pdf) (**23,346 prose words**, **32 figures and tables**, **29 display equations**, and **15 tested C11 listings**) in the classic two-column research-paper tradition—Page-1 title/abstract with immediate two-column section flow, steel-blue bold serif headings, alternating running rules and footers, MetaPost-style shadowed block diagrams, transistor/capacitor schematics, digital timing waveforms, centered display equations, and thin-ruled tables.
2. **A domain-agnostic, reusable Multi-Agent Monograph & Textbook Engine** (`.agents/skills/textbook-*`, `.agents/skills/avoid-ai-writing/`, and `tools/*.py`) designed to author large technical monographs across many context windows while preserving one plain, direct human voice, strict abbreviation discipline, and clean-room license hygiene.

---

## 1. The Monograph (`book/`)

### Building the PDF and 144 PPI PNG page previews

With Typst (`0.15+`, installed on `PATH` or at `~/.local/bin/typst`):

```bash
mkdir -p book/build

# Compile two-column research-paper PDF
typst compile --root . book/main.typ book/build/memory-2026.pdf

# Render 144 PPI page previews for visual typography & diagram inspection
typst compile --root . --format png --ppi 144 book/main.typ "book/build/page-{p}.png"
```

### Completed sections (`book/outline.yaml`)

All nine sections are drafted, cross-model reviewed (6-axis technical, mathematical, `unslop`, `avoid-ai-writing`, paragraph-justification, and abbreviation audits), visually inspected at 144 PPI, and wired into [`book/main.typ`](book/main.typ):

| Sec. | Title | File | Prose Words | Ceiling | Figures / Tables | Status |
|---:|---|---|---:|---:|---:|---|
| 1 | **Introduction** (*Why memory became the bottleneck; capacity, bandwidth, and latency; memory across today's machines; document structure*) | [`01-introduction.typ`](book/chapters/01-introduction.typ) | 1,724 | 1,995 | 3 | **Complete** |
| 2 | **Main Memory** (*SRAM vs. DRAM cells; rows, columns, banks, and bursts; refresh, channels, DDR5/LPDDR, and ECC; software consequences*) | [`02-main-memory.typ`](book/chapters/02-main-memory.typ) | 1,289 | 1,785 | 3 | **Complete** |
| 3 | **CPU Caches** (*Locality and cache hierarchy; sets, associativity, and set conflicts; writes, write-allocate, and misses; out-of-order overlap and prefetching*) | [`03-cpu-caches.typ`](book/chapters/03-cpu-caches.typ) | 2,480 | 3,465 | 4 | **Complete** |
| 4 | **Virtual Memory** (*Address spaces and four-level page tables; TLBs and huge pages; parallel cache/TLB lookup, shootdowns, and IOMMUs*) | [`04-virtual-memory.typ`](book/chapters/04-virtual-memory.typ) | 2,236 | 2,730 | 3 | **Complete** |
| 5 | **Multicore Coherence, Memory Ordering, and NUMA** (*MESI coherence and directories; false vs. true sharing; store buffers and x86-64/ARM64 ordering; NUMA scans, first-touch, and CXL*) | [`05-multicore-coherence-ordering-numa.typ`](book/chapters/05-multicore-coherence-ordering-numa.typ) | 2,588 | 3,045 | 4 | **Complete** |
| 6 | **The Operating System and Storage Boundary** (*Lazy allocation and page faults; page cache, `mmap` pitfalls, and `io_uring` direct I/O; THP, reclaim, compressed swap, and cgroups v2*) | [`06-os-and-storage-boundary.typ`](book/chapters/06-os-and-storage-boundary.typ) | 1,970 | 2,730 | 4 | **Complete** |
| 7 | **GPU and Accelerator Memory** (*Warp latency hiding and Little's Law; registers, 32-bank SRAM scratchpads, coalescing, and HBM; roofline ridge points and pinned DMA overlap*) | [`07-gpu-and-accelerator-memory.typ`](book/chapters/07-gpu-and-accelerator-memory.typ) | 2,010 | 2,940 | 4 | **Complete** |
| 8 | **What Programmers Can Do** (*~30% practical centerpiece with 15 compiled & tested C11 listings: working-set budgeting & streaming stores, struct packing & AoS/SoA, contiguous containers, loop blocking & prefetching, allocators & GC traffic, huge pages & I/O paths, multicore & NUMA placement, and GPU fusion/tiling/quantization*) | [`08-what-programmers-can-do.typ`](book/chapters/08-what-programmers-can-do.typ) | 7,043 | 9,975 | 5 | **Complete** |
| 9 | **Memory Performance Tools** (*Three-question diagnostic workflow: `perf stat` top-down & `perf mem`/`perf annotate`, `perf c2c` & `numastat`, `pahole`, `heaptrack`, Valgrind `dhat`/`cachegrind`, and GPU roofline profilers*) | [`09-memory-performance-tools.typ`](book/chapters/09-memory-performance-tools.typ) | 2,006 | 2,310 | 2 | **Complete** |
| **Total** | **All 9 Sections + Automatic Sources and Attributions** | [`book/main.typ`](book/main.typ) | **23,346** | **30,975** | **32** | **Complete** |

### Licensing and attributions

- **Prose and figures (`LICENSE-TEXT`)**: Licensed under **Creative Commons Attribution-ShareAlike 4.0 International (`CC BY-SA 4.0`)**. All 64 open-licensed human works adapted into the monograph are recorded with verified SPDX metadata and license URIs in `book/sources/*.yaml` and automatically deduplicated and credited in the PDF's *Sources and Attributions* section by [`book/template.typ`](book/template.typ).
- **Code, scripts, and engine tooling (`LICENSE-CODE`)**: Licensed under the **MIT License (`MIT`)**.
- **Bundled `avoid-ai-writing` skill (`.agents/skills/avoid-ai-writing/`)**: Authored by Conor Bronsdon (`https://github.com/conorbronsdon/avoid-ai-writing`), included under the MIT License (see [`.agents/skills/avoid-ai-writing/LICENSE`](.agents/skills/avoid-ai-writing/LICENSE) and [`NOTICE.md`](.agents/skills/avoid-ai-writing/NOTICE.md)).

---

## 2. Reusable Multi-Agent Monograph & Textbook Engine

Long-form technical monographs break naive LLM pipelines through context-window overflow, voice drift into AI clichés and acronym soup, unverified license mixing, and unchecked arithmetic or schematic bugs. This engine keeps author context **O(1) (~4k–10k tokens per section)** across arbitrary book lengths:

1. **O(1) Baton Packets (`tools/compile_chapter_baton.py`)**: Assembles a bounded Markdown packet for any section containing only editorial principles, the section's 0-to-100 contract from `book/outline.yaml`, the plain-prose **Cross-Section Narrative Baton** (`book/state/reader-baton.md`), the ~500-word **Founding Voice Exemplar** from Section 1, the verbatim trailing ~600 words of Section `N-1`, and the section's verified source manifest.
2. **Open-License Human Grounding + Two-Agent Clean Room (`textbook-harvester` & `tools/validate_sources.py`)**: Grounds prose in verified open-licensed human explanations (`adapt_prose`) while routing `All Rights Reserved` or incompatible works strictly through an isolated read-only **Clean-Room Factual Analyst** boundary (`facts_only`).
3. **Abbreviation Allowlist, Budget Gates, & Anti-Slop Checks (`textbook-chapter-author`, `avoid-ai-writing`, `book/abbreviations.txt`, & `tools/check_prose.py`)**: Enforces `avoid-ai-writing` (`detect.js --context technical`), strict abbreviation allowlisting across both prose and figure labels (`--strict-abbreviations`), per-section word ceilings (`--check-budgets`), and Typst paper craft (zero em dashes, zero bold prose, zero web-UI callout cards, zero curly quotes, zero LaTeX leaks).
4. **Fresh-Context Cross-Model 6-Axis Review + 144 PPI Visual Verification (`textbook-voice-judge`)**: Pairs drafting and reviewing across distinct models (`GPT-6.3 Astra xhigh` and `Claude Opus 5.6 xhigh`) auditing technical/mathematical accuracy, C11 compilation & sanitizers, `unslop` + `avoid-ai-writing` tells, Every-Paragraph Consequence justification, abbreviation discipline, and 144 PPI rendered PNG pages.

### Pipeline verification commands

```bash
# 1. Validate outline schema, SPDX license compatibility, and clean-room boundaries
python3 tools/validate_sources.py

# 2. Run strict abbreviation, budget, avoid-ai-writing, and Typst prose checks across all sections
python3 tools/check_prose.py --strict-abbreviations --check-budgets book/chapters/*.typ

# 3. Compile a bounded Baton Packet for any section
python3 tools/compile_chapter_baton.py 09-memory-performance-tools --out book/build/packets/09-memory-performance-tools-baton.md
```
