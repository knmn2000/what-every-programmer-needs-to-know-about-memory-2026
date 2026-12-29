---
name: textbook-chapter-author
description: Author a continuous, human-voiced Typst monograph section or chapter from a bounded Baton Packet, apply unslop and avoid-ai-writing discipline, and advance book/state/reader-baton.md. Trigger when drafting or tightening book/chapters/<slug>.typ, splitting a 10k+ word mega-section across sequential sub-baton arcs, or updating the narrative baton.
---

# Textbook Chapter Author

Write concise, continuous sections (`1,500–4,500` words per pass) from a bounded O(1) context packet so a monograph of any length reads like one seasoned practitioner teaching fundamentals—verified clean against both `unslop` and `.agents/skills/avoid-ai-writing/`.

## Procedure

### 1. Read prose guardrails and compile the bounded Baton Packet

Read `.agents/skills/avoid-ai-writing/SKILL.md`, `.agents/skills/avoid-ai-writing/references/patterns.md`, and `book/abbreviations.txt` (if present), then verify harvested sources and build the target section's deterministic context packet:

```bash
python3 tools/validate_sources.py --chapter <section-slug>
python3 tools/compile_chapter_baton.py <section-slug> --out book/build/packets/<section-slug>-baton.md
```

Read `book/build/packets/<section-slug>-baton.md` (~4k–10k tokens) and `book/template.typ` (for MetaPost, circuit, waveform, and table primitives). Keep other finished sections out of context so attention stays focused on the active seam, the Voice Exemplar, and the section's harvested sources.

**Completion criterion:** `avoid-ai-writing` rules, `book/abbreviations.txt`, `book/template.typ`, and the compiled Baton Packet (`sources_ready=True`) are read in full.

### 2. Draft `book/chapters/<section-slug>.typ` with fundamentals-first discipline

Write the section in one continuous pass (or sequential ~3,500–4,500-word arcs for mega-sections exceeding `5,500` target words, passing a brief intra-section sub-baton and trailing ~500 words across each seam):

- **Every-paragraph consequence test**: Before keeping any paragraph, ask: *What can the reader explain, predict, calculate, or decide after reading this paragraph that they could not before?* Delete paragraphs that only announce upcoming topics, reassure the reader, restate the previous paragraph, or prove awareness of obscure exceptions. Inspect the last sentence of every paragraph independently and cut tidy restatement morals.
- **Abbreviation budget**: Introduce at most **5 new abbreviations** per section. Every abbreviation in prose or figure labels must appear on `book/abbreviations.txt`, be expanded on first use, and be used at least 5 times—otherwise spell it out in plain English. Never reuse one abbreviation for two different concepts.
- **Fundamentals over vendor trivia**: Exclude commercial product SKUs, hardware-generation histories, ISA extension flags, and instruction mnemonics from body prose unless a concrete platform difference changes whether ordinary software is correct or fast (for example, code that works on one architecture failing on another).
- **Problem, then plain words, then name**: Never use a technical term before defining it. Keep roadmaps under 200 words with zero undefined terms.
- **One reference machine with round numbers & stop at the visible effect**: State machine assumptions clearly once rather than repeating `"illustrative"`, `"hypothetical"`, `"assumed"`, or `"nominal"` in every paragraph. Cap hardware-variation footnotes at one per major `==` subsection. Once the reader can predict software behavior, stop—skip transistor-level walks, link-encoding math, or rival vendor protocols.
- **Honor the seam without acknowledgment loops**: In continuous two-column flow, open directly on the new technical question without recapping the prior section, unpack the *Active simplifications* in `reader-baton.md`, and refer to *"this paper"* (never *"this book"* or *"Chapter N"*). End sections on one concrete unresolved problem rather than a catalog previewing the next section's answer.
- **Connect ideas by concept, never by bare section numbers**: Explain *how ideas and mechanisms build on or combine with each other* rather than routing readers through bare numbers (`"as noted in Section 1.2"`, `"Sections 2 through 5"`). Include a quiet parenthetical pointer like `(Section 8)` only after naming the concept for an explicit skip-ahead target.
- **Natural pacing and unslop / `avoid-ai-writing` hygiene**:
  - Break paragraphs where the question changes instead of cramming claim + example + exception + moral into uniform 90–110-word mini-essays.
  - Use a concluding list only where readers genuinely need a decision rule or skip shortcut—never repeat a boilerplate `"Do not worry if..."` + 4-bullet formula across sections.
  - Strip `*bold*` emphasis from body prose and list items (zero `- *Label.*` or `- *Label:*` habits; use `_italics_` sparingly on first definition).
  - Avoid Tier 1A/1B vocabulary, Tier 2 clusters, transition flags (`notably`, `moreover`, `furthermore`, `when it comes to`), hollow intensifiers (`actually`, `remarkably`), mannered metaphors, active-voice violations, unsupported coverage percentages, negative-parallelism crutches (`"not X, but Y"` dismissing an unproposed alternative), and prose em dashes (`—`).
  - Float classic vector figures directly on white paper (`mp-block`, clean line schematics, plain-English timing waveforms, thin-ruled tables) with concise `Figure N.M:` / `Table N.M:` captions and no outer web-UI cards. Use straight ASCII quotes and `$approx 32 "ns"$` instead of Typst NBSP `~32`.
- **Word target is a ceiling**: Unused words stay unused. Do not pad prose to hit a word count or to balance columns.

Wire `#include "chapters/<section-slug>.typ"` and `yaml("sources/<section-slug>.yaml")` into `book/main.typ`.

**Completion criterion:** `book/chapters/<section-slug>.typ` is authored within its ceiling, passes the consequence test and abbreviation budget, and is wired into `book/main.typ`.

### 3. Pass automated prose, abbreviation, budget, and Typst gates

Run `tools/check_prose.py` with strict abbreviation and budget enforcement and compile the PDF:

```bash
python3 tools/check_prose.py --strict-abbreviations --check-budgets book/chapters/<section-slug>.typ
~/.local/bin/typst compile book/main.typ book/build/<book-slug>.pdf
```

Fix every error and review every printed editorial advisory before handoff.

**Completion criterion:** Both `python3 tools/check_prose.py --strict-abbreviations --check-budgets` and `typst compile` exit 0.

### 4. Advance `book/state/reader-baton.md`

Update `book/state/reader-baton.md` in plain prose (<1,500 words): record only genuinely earned fundamentals (never vendor trivia or unallowlisted abbreviations), set **Active simplifications to unpack next** for Section `N+1`, and update **Open forward promises**.

**Completion criterion:** `book/state/reader-baton.md` reflects the post-Section-`N` reader state in under 1,500 words, ready for `textbook-voice-judge`.
