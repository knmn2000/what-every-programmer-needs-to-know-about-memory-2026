---
name: textbook-architect
description: Bootstrap or restructure a multi-section Typst research monograph or textbook. Trigger when starting a new monograph, map-digesting an oversized reference corpus into book/state/digests/, designing progressive 0-to-100 section ramps in book/outline.yaml, or establishing Section 1 as the voice exemplar.
---

# Textbook Architect

Design the structural, typographic, and narrative foundation of a long-form Typst monograph or textbook (`30,000–300,000+` words) so independent section runs read as one thoughtful human systems author. Keep all subject-specific facts inside `book/`; keep skills and `tools/*.py` domain-agnostic.

## Procedure

### 1. Map-digest oversized reference corpora (when input material exceeds ~40,000 words)

When upstream papers, textbooks, specifications, or lecture corpora exceed a single context window, digest them across real context boundaries before planning sections:

1. Partition the corpus into self-contained units small enough for one read-only pass.
2. Dispatch built-in `research` subagents (at most 2 concurrently) to read each unit and write `book/state/digests/<part-slug>.md` capturing:
   - Exact upstream title, authors, URL/path, and verified license (`SPDX` identifier + where verified).
   - Core mechanisms, prerequisite dependencies, and candidate back-of-the-envelope equations or tables.
   - Classification for downstream harvesting: `adapt_prose` (compatible open license) versus `facts_only` (All Rights Reserved, `NC`/`ND`, unverified, or copyleft-incompatible—strip all original quotes, analogies, and diagram layouts inside the digest).
3. Synthesize the monograph's progression from `book/state/digests/*.md` alone.

**Completion criterion:** Every oversized reference source has a written digest in `book/state/digests/` with verified license classification, or the entire reference set fits directly in context.

### 2. Design the 0-to-100 outline (`book/outline.yaml`) and dual licenses

Create `LICENSE-TEXT` (prose and figures, e.g., `CC BY-SA 4.0`) and `LICENSE-CODE` (code listings, scripts, and tooling, e.g., `MIT`), then author `book/outline.yaml`:

- **`book` mapping**: `title`, `author`, `year`, `edition`, `format` (`two-column-research-paper` by default, or `single-column-book`), `licenses.prose_and_figures` (`spdx`, `label`, `file`), `licenses.code_and_scripts` (`spdx`, `label`, `file`), `target_total_words`, and `editorial_principles` stating voice, scope boundaries, and `.agents/skills/avoid-ai-writing/` compliance.
- **`chapters` sequence** (representing top-level paper sections in research-paper mode): Order topics from zero assumed domain jargon to deep synthesis and practical application. Give every entry:
  - `number`, `slug` (`01-...`), `file` (`chapters/<slug>.typ`), `sources_file` (`sources/<slug>.yaml`), `title`, `status` (`planned` | `drafted`), `target_words`, and `share_of_book`.
  - `reader_goal` and candid `skip_guidance` telling anxious practitioners which hardware/theory subsections they can skim first and where the central practical sections live.
  - `ramp_0_to_100` (`big_picture` -> `conceptual_model` -> `deeper_mechanics` -> `developer_takeaway`) and `sections` summaries.

**Completion criterion:** `LICENSE-TEXT`, `LICENSE-CODE`, and `book/outline.yaml` exist on disk and pass `python3 tools/validate_sources.py` schema checks.

### 3. Build the two-column research-paper Typst template and seed the Narrative Baton

Create `book/template.typ`, `book/main.typ`, and `book/state/reader-baton.md`:

- **`book/template.typ` (default `layout-mode: "paper"` two-column research paper, optional `"book"` mode)**:
  - `us-letter` two-column layout (`columns: 2, gutter: 0.28in`), `Libertinus Serif` (`9.8pt`) justified prose, continuous steel-blue bold `Libertinus Serif` numbered headings (`1`, `1.1`, `1.1.1`) without forced pagebreaks, and plain `DejaVu Sans Mono` inline code without background pills.
  - Page-1 full-width top float (`place(top + center, scope: "parent", float: true)`) holding centered title, author, date, and indented single-column **Abstract**, with Section 1 starting immediately in two columns below and a thin black-bordered license box anchored at the bottom of Column 1 on Page 1.
  - Pages `> 1`: thin full-width top and bottom horizontal rules with alternating odd/even three-part footers (`Author | Version | Page` vs. `Page | Version | Title`), continuous column footnotes, per-section `Figure N.M:` and `Table N.M:` captions, MetaPost-style sharp-cornered shadowed block primitives (`mp-block`, `mp-harrow`, `mp-varrow`), circuit primitives (`ckt-dot`, `ckt-ground`), waveform primitives (`wf-hex`, `wf-clock`), and automatic *Sources and Attributions* back-matter rendered from `book/sources/*.yaml`.
- **`book/state/reader-baton.md`**: Write an initial plain-prose baton (<1,800 words) with four headings: *Earned reader mental model*, *Active simplifications to unpack next*, *Open forward promises*, and *Paper voice, visual, & `avoid-ai-writing` guardrails*.

**Completion criterion:** `book/template.typ`, `book/main.typ`, and `book/state/reader-baton.md` exist on disk and compile cleanly with `typst compile`.

### 4. Lock in Section 1 as the Founding Voice Exemplar

Before drafting Section 2 or fanning out work, run `textbook-harvester` -> `textbook-chapter-author` -> `textbook-voice-judge` end-to-end on Section 1. Section 1's opening ~500 words become the **Voice Exemplar** embedded by `tools/compile_chapter_baton.py` into every subsequent Baton Packet.

**Completion criterion:** Section 1 passes `python3 tools/validate_sources.py`, `python3 tools/check_prose.py` (including `avoid-ai-writing/scripts/detect.js`), independent Voice & Reader Judge review, and `144 PPI` PNG visual inspection, with `book/state/reader-baton.md` updated through Section 1.
