# What Every Programmer Needs to Know About Memory in 2026

**Author:** Karan Mannan  
**Version:** Version 1.0 (December 2026)  
**Licenses:** [`CC BY-SA 4.0`](LICENSE-TEXT) for prose and figures · [`MIT`](LICENSE-CODE) for code listings, scripts, and engine tooling

This repository contains two deliverables built together:

1. **A standalone 2026 systems research monograph in Typst** (`book/`), typeset in the classic two-column research-paper tradition—with Page-1 abstract and immediate two-column section flow, steel-blue bold serif headings, alternating running rules and footers, MetaPost-style drop-shadowed block diagrams, gate-level transistor and DRAM array schematics, digital timing waveforms, centered display equations, and thin-ruled LaTeX tables.
2. **A domain-agnostic, reusable Multi-Agent Monograph & Textbook Engine** (`.agents/skills/textbook-*`, `.agents/skills/avoid-ai-writing/`, and `tools/*.py`) capable of authoring 40,000-to-300,000-word technical works across many context windows while reading as **one human author**.

---

## 1. The Monograph (`book/`)

### Building the PDF and 144 PPI PNG page previews

With Typst (`0.15+`, installed at `~/.local/bin/typst` or on `PATH`):

```bash
mkdir -p book/build

# Compile two-column research-paper PDF
~/.local/bin/typst compile book/main.typ book/build/memory-2026.pdf

# Render 144 PPI page previews for visual typography & schematic inspection
~/.local/bin/typst compile --format png --ppi 144 book/main.typ book/build/page-{p}.png
```

### Monograph roadmap (`book/outline.yaml`)

The paper climbs from physical memory cells up to heterogeneous CPU/GPU servers, dedicating roughly a third of its length (~13,600 of ~40,000 words) to practical software optimization in Section 8:

| Sec. | Title | File | Target Words | Status |
|---:|---|---|---:|---|
| 1 | **Introduction** (*Why Memory Became the Bottleneck; Capacity, Bandwidth, and Latency; Memory Across Today's Machines; Document Structure and Scope*) | [`book/chapters/01-introduction.typ`](book/chapters/01-introduction.typ) | ~2,400 | **Drafted & reviewed** |
| 2 | **Main Memory** (*Why Computers Use Both SRAM and DRAM [6-T SRAM & 1-T DRAM schematics]; Rows, Columns, Banks, and Bursts [array, waveform, & DDR5 timings]; Refresh, Channels, and Modern DDR5 and LPDDR5X [16n prefetch & ECC]; What Main-Memory Physics Means for Software*) | [`book/chapters/02-main-memory.typ`](book/chapters/02-main-memory.typ) | ~3,100 | **Drafted & reviewed** |
| 3 | **CPU Caches** (*CPU Caches in the Big Picture; Cache Operation at a High Level; Associativity and Cache Implementation Details; Prefetching and Memory-Level Parallelism*) | `book/chapters/03-cpu-caches.typ` | ~4,200 | Queued next on [`reader-baton.md`](book/state/reader-baton.md) |
| 4 | **Virtual Memory** (*Address Spaces and Multi-Level Page Tables; TLBs and Huge Pages; Interaction with Caches, Context Switches, and IOMMUs*) | `book/chapters/04-virtual-memory.typ` | ~3,400 | Planned |
| 5 | **Multicore Coherence, Memory Ordering, and NUMA** (*Cache Coherence Protocols; True/False Sharing and Atomics; Store Buffers and Memory Ordering; Chiplet, Multi-Socket, and CXL NUMA*) | `book/chapters/05-multicore-coherence-ordering-numa.typ` | ~3,800 | Planned |
| 6 | **The Operating System and Storage Boundary** (*Lazy Allocation and Page Faults; Linux Page Cache, `mmap`, `io_uring`, and NVMe DMA; THP, Reclaim, and Cgroups v2*) | `book/chapters/06-os-and-storage-boundary.typ` | ~3,000 | Planned |
| 7 | **GPU and Accelerator Memory** (*Throughput Latency Hiding vs. CPU Caches; Registers, Shared SRAM Scratchpads, L2, HBM, and Coalescing; Arithmetic Intensity, Rooflines, and Host Transfers*) | `book/chapters/07-gpu-and-accelerator-memory.typ` | ~3,400 | Planned |
| 8 | **What Programmers Can Do** (*The ~34% practical centerpiece: working-set budgeting & cache bypass, struct packing & AoS/SoA, contiguous containers, loop blocking & prefetching, heap allocators, huge pages/TLB tuning, multicore/NUMA scaling, and GPU kernel fusion*) | `book/chapters/08-what-programmers-can-do.typ` | ~13,600 | Planned |
| 9 | **Memory Performance Tools** (*Hardware Performance Counters and Load-Latency Sampling; `perf c2c` False Sharing and NUMA Diagnostics; Layout, Heap, and Accelerator Profilers*) | `book/chapters/09-memory-performance-tools.typ` | ~2,600 | Planned |

### Licensing and attributions

- **Prose and figures (`LICENSE-TEXT`)**: Licensed under **Creative Commons Attribution-ShareAlike 4.0 International (`CC BY-SA 4.0`)**. Open-licensed human works adapted into each section are recorded with verified SPDX metadata in `book/sources/*.yaml` and automatically credited in the PDF's *Sources and Attributions* section by [`book/template.typ`](book/template.typ).
- **Code, scripts, and engine tooling (`LICENSE-CODE`)**: Licensed under the **MIT License (`MIT`)**.
- **Bundled `avoid-ai-writing` skill (`.agents/skills/avoid-ai-writing/`)**: Authored by Conor Bronsdon (`https://github.com/conorbronsdon/avoid-ai-writing`), included under the MIT License (see [`.agents/skills/avoid-ai-writing/LICENSE`](.agents/skills/avoid-ai-writing/LICENSE) and [`NOTICE.md`](.agents/skills/avoid-ai-writing/NOTICE.md)).

---

## 2. Reusable Multi-Agent Monograph & Textbook Engine

Long-form technical monographs break naive LLM pipelines through context-window overflow, voice drift into bold-bullet outlines and AI clichés, unverified license mixing, and unchecked arithmetic or schematic-layout bugs. This engine keeps author context **O(1) (~4k–10k tokens per section)** across arbitrary book lengths:

1. **O(1) Baton Packets (`tools/compile_chapter_baton.py`)**: Assembles a bounded Markdown packet for the target section containing only editorial principles, the section's 0-to-100 contract from `outline.yaml`, the plain-prose **Cross-Section Narrative Baton** (`book/state/reader-baton.md`), the ~500-word **Founding Voice Exemplar** from Section 1, the verbatim trailing ~600 words of Section `N-1`, and the section's verified source manifest.
2. **Open-License Human Grounding + Two-Agent Clean Room (`textbook-harvester` & `tools/validate_sources.py`)**: Grounds prose in verified open-licensed human explanations (`adapt_prose`) while routing `All Rights Reserved` or incompatible works strictly through an isolated read-only **Clean-Room Factual Analyst** subagent (`facts_only`).
3. **`avoid-ai-writing` Integration + Research-Paper Craft (`textbook-chapter-author`, `avoid-ai-writing`, & `tools/check_prose.py`)**: `tools/check_prose.py` extracts clean Markdown prose from each `.typ` file and invokes `node .agents/skills/avoid-ai-writing/scripts/detect.js --context technical --source-mode rendered-markdown` alongside Typst checks forbidding bold-phrase overuse, list-label period walls, web-UI callout cards, prose em dashes, curly quotes, and LaTeX math leaks. `book/template.typ` defaults to `layout-mode: "paper"` (two-column research paper) and also supports `layout-mode: "book"` (single-column).
4. **Fresh-Context High-Reasoning Judge + 144 PPI Visual Verification (`textbook-voice-judge`)**: Dispatches an independent high-reasoning judge (e.g., Gemini Neon High via T3 `delegate_task`) auditing full `avoid-ai-writing` P0/P1/P2 judgment rules, paper pacing, and equation accuracy before high-resolution visual inspection of every rendered PNG page.

### Pipeline verification commands

```bash
# 1. Validate outline schema, SPDX license compatibility, and clean-room boundaries
python3 tools/validate_sources.py

# 2. Run avoid-ai-writing (detect.js) and Typst research-paper prose checks
python3 tools/check_prose.py book/chapters/01-introduction.typ book/chapters/02-main-memory.typ

# 3. Compile a bounded Baton Packet for the next section (Section 3: CPU Caches)
python3 tools/compile_chapter_baton.py 03-cpu-caches --out book/build/packets/03-cpu-caches-baton.md
```
