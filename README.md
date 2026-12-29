# What Every Programmer Needs to Know About Memory in 2026

**Author:** Karan Mannan  
**Edition:** First Edition (2026)  
**Licenses:** [`CC BY-SA 4.0`](LICENSE-TEXT) for prose and figures · [`MIT`](LICENSE-CODE) for code listings, scripts, and textbook-engine tooling

This repository contains two things built together:

1. **A standalone 2026 computer-systems monograph in Typst** (`book/`), teaching modern memory systems from first principles—DRAM physics, CPU caches, virtual memory, multicore coherence and NUMA, the Linux kernel and NVMe storage boundary, GPU/accelerator HBM and scratchpads, practical software layout and concurrency design, and modern memory profiling tools.
2. **A domain-agnostic, reusable Multi-Agent Textbook & Monograph Engine** (`.agents/skills/textbook-*` and `tools/*.py`) capable of authoring 40,000-to-300,000-word technical books across many context windows while reading like **one thoughtful human author**.

---

## 1. The Monograph (`book/`)

### Building the PDF and PNG page previews

With Typst (`0.15+`, installed at `~/.local/bin/typst` or on `PATH`):

```bash
mkdir -p book/build

# Compile publication PDF
~/.local/bin/typst compile book/main.typ book/build/memory-2026.pdf

# Render 144 PPI page previews for visual typography & diagram inspection
~/.local/bin/typst compile --format png --ppi 144 book/main.typ book/build/page-{p}.png
```

### Monograph roadmap (`book/outline.yaml`)

The book climbs smoothly from physical bits to complete heterogeneous clusters, dedicating roughly a third of its total length (~13,600 of ~40,000 words) to practical software engineering in Chapter 8:

| Ch. | Title | File | Target Words | Status |
|---:|---|---|---:|---|
| 1 | **Introduction** (*Why memory became the bottleneck; Capacity, bandwidth, and latency; Memory across today's machines; Scope and how to read this book*) | [`book/chapters/01-introduction.typ`](book/chapters/01-introduction.typ) | ~2,600 (actual: ~2,875) | **Drafted & reviewed** |
| 2 | **Main memory** (*Why computers use both SRAM and DRAM; Rows, columns, banks, and bursts; Refresh, channels, and modern DDR5 and LPDDR5X; What main-memory physics means for software*) | [`book/chapters/02-main-memory.typ`](book/chapters/02-main-memory.typ) | ~3,400 (actual: ~3,250) | **Drafted & reviewed** |
| 3 | **CPU caches** (*Locality and hierarchy; Cache lines, sets, tags, and associativity; Reads, writes, evictions, and dirty lines; Prefetching and memory-level parallelism*) | `book/chapters/03-cpu-caches.typ` | ~4,200 | Queued next on [`reader-baton.md`](book/state/reader-baton.md) |
| 4 | **Virtual memory** (*Virtual address spaces; Page tables and hardware walks; TLBs and huge pages; VIPT caches and device IOMMUs*) | `book/chapters/04-virtual-memory.typ` | ~3,400 | Planned |
| 5 | **Multicore coherence, memory ordering, and NUMA** (*MESI/directory coherence; True/false sharing and atomics; Store buffers and ordering; Chiplets, sockets, and CXL NUMA*) | `book/chapters/05-multicore-coherence-ordering-numa.typ` | ~3,800 | Planned |
| 6 | **The operating system and storage boundary** (*VMAs and page faults; Linux page cache, `mmap`, `io_uring`, and NVMe DMA; THP and compressed swap; cgroups v2 memory limits*) | `book/chapters/06-os-and-storage-boundary.typ` | ~3,000 | Planned |
| 7 | **GPU and accelerator memory** (*Latency minimization vs. throughput hiding; Registers, shared SRAM scratchpads, L2, and 3D-stacked HBM; Coalescing and rooflines; Host-device interconnects*) | `book/chapters/07-gpu-and-accelerator-memory.typ` | ~3,400 | Planned |
| 8 | **What programmers can do** (*The ~34% practical centerpiece: working-set budgeting, struct packing & AoS/SoA, contiguous containers, loop blocking, heap allocators, TLB tuning, multicore/NUMA scaling, and GPU kernel fusion*) | `book/chapters/08-what-programmers-can-do.typ` | ~13,600 | Planned |
| 9 | **Memory performance tools** (*Top-down `perf` stall triage; `perf c2c` false-sharing and NUMA diagnostics; Layout and heap profilers; GPU roofline and HBM profilers*) | `book/chapters/09-memory-performance-tools.typ` | ~2,600 | Planned |

### Dual licensing and attribution

- **Prose and figures (`LICENSE-TEXT`)**: Licensed under **Creative Commons Attribution-ShareAlike 4.0 International (`CC BY-SA 4.0`)**. Open-licensed human works adapted into each chapter are recorded with verified SPDX metadata in `book/sources/*.yaml` and automatically credited in the PDF's *Sources and attributions* section by [`book/template.typ`](book/template.typ).
- **Code, scripts, and engine tooling (`LICENSE-CODE`)**: Licensed under the **MIT License (`MIT`)**.

---

## 2. Reusable Multi-Agent Textbook Engine (`.agents/skills/` & `tools/`)

Long-form technical books break naive single-agent and multi-agent pipelines in four predictable ways: context bloat as the manuscript grows, voice drift into fragmented datasheet bullets or AI clichés, copyright contamination from unverified sources, and silent arithmetic or diagram-wrap bugs.

This engine solves all four while keeping prompt context **O(1) (~4k–10k tokens per chapter)** even on a 300,000-word textbook:

1. **O(1) Chapter Baton Packets (`tools/compile_chapter_baton.py`)**: Instead of feeding every prior chapter into the next writer's window, each chapter author receives a deterministic packet containing only: book editorial principles, the target chapter's 0-to-100 contract from `outline.yaml`, the compact plain-prose **Cross-Chapter Narrative Baton** (`book/state/reader-baton.md`), the opening ~500-word **Founding Voice Exemplar** from Chapter 1, the verbatim trailing ~600 words of Chapter `N-1` (for invisible chapter-to-chapter seams), and the chapter's verified source manifest.
2. **Open-License Human Grounding + Two-Agent Clean Room (`textbook-harvester` & `tools/validate_sources.py`)**: Every chapter harvests real open-licensed human explanations (`adapt_prose`, auto-attributed in back-matter) to anchor natural pedagogical pacing, while routing `All Rights Reserved` or license-incompatible works strictly through an isolated read-only **Clean-Room Factual Analyst** subagent (`facts_only`, verified free of verbatim quotes).
3. **Whole-Chapter Human Whiteboard Craft (`textbook-chapter-author` & `tools/check_prose.py`)**: Chapters are drafted as continuous `2,500–5,000`-word narratives (or sequential ~4,000-word sub-baton arcs for 10k+ word mega-chapters) opening mechanisms with 2-line `#envelope-calc` math before terminology, using flowing prose over bold-bullet walls, tucking caveats into `#footnote[...]`, drawing native Typst vector schematics, and stripping `$unslop` clichés without chopping sentences into robotic Simplified Technical English.
4. **Fresh-Context High-Reasoning Judge + 144 PPI Visual Inspection (`textbook-voice-judge`)**: An independent fresh-context reader judge (e.g., Gemini Neon High via T3 `delegate_task` or a fresh `research` subagent) audits cross-chapter continuity, 0-to-100 ramp, human warmth, and napkin-math consistency before every rendered PNG page is visually checked.

### Pipeline skills & CLI tools

- **Skills** (standard `SKILL.md` format, zero custom agent definitions):
  - [`.agents/skills/textbook-architect/SKILL.md`](.agents/skills/textbook-architect/SKILL.md) — Corpus map-digests, 0-to-100 `outline.yaml`, Typst template, and Chapter 1 Voice Exemplar setup.
  - [`.agents/skills/textbook-harvester/SKILL.md`](.agents/skills/textbook-harvester/SKILL.md) — Verified `adapt_prose` harvesting and Two-Agent Clean-Room `facts_only` extraction.
  - [`.agents/skills/textbook-chapter-author/SKILL.md`](.agents/skills/textbook-chapter-author/SKILL.md) — Bounded Baton Packet compilation, continuous chapter authoring, and advancing `reader-baton.md`.
  - [`.agents/skills/textbook-voice-judge/SKILL.md`](.agents/skills/textbook-voice-judge/SKILL.md) — Independent high-reasoning editorial critique, revision, and 144 PPI visual verification.
- **Verification & baton scripts**:
  ```bash
  # 1. Validate outline schema, SPDX license compatibility, and clean-room boundaries
  python3 tools/validate_sources.py

  # 2. Lint chapter Typst files for $unslop hygiene, math/figure safety, and prose balance
  python3 tools/check_prose.py book/chapters/01-introduction.typ book/chapters/02-main-memory.typ

  # 3. Compile a bounded Chapter Baton Packet for the next chapter (e.g. Chapter 3)
  python3 tools/compile_chapter_baton.py 03-cpu-caches --out book/build/packets/03-cpu-caches-baton.md
  ```

### Authoring the remaining chapters (or starting a new book)

- **To author Chapter `N` of this monograph** (starting with `03-cpu-caches`):
  1. Run `textbook-harvester` for `03-cpu-caches` -> writes `book/sources/03-cpu-caches.yaml` and passes `python3 tools/validate_sources.py`.
  2. Run `textbook-chapter-author` for `03-cpu-caches` -> compiles `03-cpu-caches-baton.md`, drafts `book/chapters/03-cpu-caches.typ`, wires `book/main.typ`, passes `tools/check_prose.py` + `typst compile`, and updates `book/state/reader-baton.md`.
  3. Run `textbook-voice-judge` for `03-cpu-caches` -> critiques with a fresh high-reasoning reader judge, applies revisions, visually inspects 144 PPI PNG pages, and marks `03-cpu-caches` `drafted` in `book/outline.yaml`.
- **To start a brand-new textbook on another domain**: copy `.agents/skills/textbook-*`, `tools/*.py`, and `AGENTS.md` into a fresh repository (or pass `--book-dir <new-book-dir>`) and run `textbook-architect`.
