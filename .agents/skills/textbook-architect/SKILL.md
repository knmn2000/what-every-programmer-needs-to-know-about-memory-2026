---
name: textbook-architect
description: Bootstrap or restructure a multi-chapter Typst textbook or monograph. Trigger when starting a new book, map-digesting an oversized reference corpus into book/state/digests/, designing progressive 0-to-100 chapter ramps in book/outline.yaml, or establishing Chapter 1 as the voice exemplar.
---

# Textbook Architect

Design the structural, typographic, and narrative foundation of a book-length Typst work (`30,000–300,000+` words) so independent chapter runs read as one thoughtful human author. Keep all book-specific facts inside `book/`; keep skills and `tools/*.py` domain-agnostic.

## Procedure

### 1. Map-digest oversized reference corpora (when input material exceeds ~40,000 words)

When upstream textbooks, specifications, or lecture corpora exceed a single context window, digest them across real context boundaries before planning chapters:

1. Partition the corpus into self-contained units (parts, chapters, or topic bundles) small enough for one read-only pass.
2. Dispatch built-in `research` subagents (at most 2 concurrently) to read each unit and write `book/state/digests/<part-slug>.md` capturing:
   - Exact upstream title, authors, URL/path, and verified license (`SPDX` identifier + where verified).
   - Core mechanisms, prerequisite dependencies, and candidate back-of-the-envelope calculations.
   - Classification for downstream harvesting: `adapt_prose` (compatible open license) versus `facts_only` (All Rights Reserved, `NC`/`ND`, unverified, or copyleft-incompatible—strip all original quotes, analogies, and diagram layouts inside the digest).
3. Synthesize the book's progression from `book/state/digests/*.md` alone.

**Completion criterion:** Every oversized reference source has a written digest in `book/state/digests/` with verified license classification, or the entire reference set fits directly in context.

### 2. Design the 0-to-100 outline (`book/outline.yaml`) and dual licenses

Create `LICENSE-TEXT` (prose and figures, e.g., `CC BY-SA 4.0`) and `LICENSE-CODE` (code listings, scripts, and tooling, e.g., `MIT`), then author `book/outline.yaml`:

- **`book` mapping**: `title`, `author`, `year`, `edition`, `licenses.prose_and_figures` (`spdx`, `label`, `file`), `licenses.code_and_scripts` (`spdx`, `label`, `file`), `target_total_words`, and `editorial_principles` stating the book's voice, scope assumptions, and universal fundamentals bar (teach enduring mechanisms from basics rather than local host benchmark logs or historical diff changelogs).
- **`chapters` sequence**: Order chapters from zero assumed domain jargon to deep synthesis and practical application. Give every chapter:
  - `number`, `slug` (`01-...`), `file` (`chapters/<slug>.typ`), `sources_file` (`sources/<slug>.yaml`), `title` (sentence case), `status` (`planned` | `drafted`), `target_words`, and `share_of_book`.
  - `reader_goal` and candid `skip_guidance` (telling impatient practitioners which foundational sections they can skim first and where practical centerpiece chapters live).
  - `ramp_0_to_100` with four explicit stages: `big_picture` -> `conceptual_model` -> `deeper_mechanics` -> `developer_takeaway` (or practitioner takeaway).
  - `sections` list with sentence-case `title` and concise `summary`.

**Completion criterion:** `LICENSE-TEXT`, `LICENSE-CODE`, and `book/outline.yaml` exist on disk, and `book/outline.yaml` passes `python3 tools/validate_sources.py` schema checks.

### 3. Build the Typst template and seed the Cross-Chapter Narrative Baton

Create `book/template.typ`, `book/main.typ`, and `book/state/reader-baton.md`:

- **`book/template.typ`**:
  - Warm long-form book typography: `Libertinus Serif` (`10.5pt`) for body text, `DejaVu Sans` for sentence-case headings, figure captions, and compact monochrome + 1-accent vector diagram primitives (`diag-box`, `diag-link`), and plain `DejaVu Sans Mono` for inline code without grey pill boxes.
  - Per-chapter footnote counter resets (`counter(footnote).update(0)` on level-1 headings) with clean bottom-of-page rules, plus an `#envelope-calc(title: ...)[...]` block helper for 2-line back-of-the-envelope calculations.
  - Automatic *Sources and attributions* back-matter section iterating `source-manifests` loaded via Typst `yaml(...)` and crediting every `adapt_prose` entry.
- **`book/state/reader-baton.md`**: Write an initial plain-prose baton (never a dictionary glossary) with four headings: *Earned reader mental model*, *Active simplifications to unpack next*, *Open forward promises*, and *Voice & rhythm notes*.

**Completion criterion:** `book/template.typ`, `book/main.typ`, and `book/state/reader-baton.md` exist on disk and compile cleanly with `typst compile`.

### 4. Lock in Chapter 1 as the Founding Voice Exemplar

Before drafting Chapter 2 or fanning out work, run `textbook-harvester` -> `textbook-chapter-author` -> `textbook-voice-judge` end-to-end on Chapter 1. Chapter 1's opening ~500 words become the **Voice Exemplar** automatically embedded by `tools/compile_chapter_baton.py` into every subsequent chapter's Baton Packet.

**Completion criterion:** Chapter 1 passes `python3 tools/validate_sources.py`, `python3 tools/check_prose.py`, independent Voice & Reader Judge review, and `144 PPI` PNG visual inspection, with `book/state/reader-baton.md` updated through Chapter 1.
