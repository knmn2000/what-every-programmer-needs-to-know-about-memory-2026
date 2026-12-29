---
name: textbook-voice-judge
description: Critique a drafted monograph section with an independent high-reasoning reader judge using both unslop and avoid-ai-writing, enforce paragraph justification and abbreviation budgets, and visually verify 144 PPI rendered PNG pages. Trigger after drafting or revising book/chapters/<slug>.typ.
---

# Textbook Voice Judge

Every section passes an independent fresh-context editorial, fundamentals, `unslop`, and `avoid-ai-writing` critique plus a page-by-page `144 PPI` visual PNG inspection before its status becomes `drafted`. Every 2–3 sections (and at completion), run a cross-section audit to catch repeated templates and cumulative abbreviation creep.

## Procedure

### 1. Run an independent fresh-context Fundamentals, `unslop`, & `avoid-ai-writing` Judge

Dispatch a read-only review task across a real context boundary:

- **Preferred (T3 orchestrator available)**: Call `delegate_task` with `role: "review"`, `mode: "async"`, and an explicit high-reasoning cross-family model target (waiting on reactive wakeup without polling).
- **Fallback (standalone harness)**: Call `invoke_subagent` using the built-in `research` subagent.

Instruct the judge not to edit files or spawn subagents, to read `unslop` (rules 3–33), `.agents/skills/avoid-ai-writing/SKILL.md`, `.agents/skills/avoid-ai-writing/references/patterns.md`, `book/abbreviations.txt`, `book/state/reader-baton.md`, the trailing ~600 words of Section `N-1`, and `book/chapters/<section-slug>.typ`, and to deliver an unsparing line-referenced critique across six mandatory axes:

1. **Paragraph-by-paragraph justification audit (MANDATORY)**: Give EVERY paragraph `KEEP`, `TIGHTEN`, `MOVE`, or `CUT` with a one-sentence answer to: *What can the reader explain, predict, calculate, or decide after reading this paragraph that they could not before?* Inspect the last sentence of every paragraph independently for tidy restatement morals. Propose cuts worth at least 10%, or defend the three weakest paragraphs by line number. A review without this table is incomplete.
2. **Abbreviation & vendor-trivia audit (MANDATORY)**: List every abbreviation/acronym with first use, count, definition check, and allowlist status (`book/abbreviations.txt`). Fail the section on any undefined, off-allowlist, or low-frequency (<5 uses) abbreviation, or on vendor SKUs, hardware-generation histories, ISA extension flags, or instruction mnemonics that do not directly change whether ordinary software is correct or fast.
3. **Full `unslop` + `avoid-ai-writing` P0/P1/P2 audit**: Catch every AI smell `detect.js` misses: uniform paragraph cadence, complete-essay 100-word paragraphs, repeated checkpoint/reassurance templates (`"Do not worry if..."` + 4 rules), mannered metaphors, active-voice violations, weak verbs + adverbs, negative-parallelism crutches (`"not X, but Y"`), defensive footnote stacking, unsupported coverage claims (`"most programs"`, `"90%"`), and over-compression.
4. **Fundamentals-first 0-to-100 ramp & seam continuity**: Read as a working programmer with no hardware background and report the first sentence that loses you. Verify plain motivation precedes terms, concept-first narrative linking replaces bare section-number catalogs, and the closing poses one concrete unresolved problem without previewing the next section's answer. Allow challenging Section 1's exemplar if a defect originates there.
5. **Technical, equation, & diagram accuracy (delete/generalize before caveating)**: Classify major numerical claims as assumed, derived, or measured (verify measured citations against primary sources). **Fix accuracy issues by deleting or generalizing first; adding a hedge or footnote is the last resort.** Audit every figure and table for mismatched units, wiring errors, and unallowlisted abbreviations.
6. **Word ceiling & pacing**: Enforce `target_words` from `book/outline.yaml` as a hard ceiling; verify column balance is never achieved by padding prose.

**Completion criterion:** Fresh-context judge completes and returns concrete, line-numbered findings including the paragraph justification table and abbreviation inventory.

### 2. Apply editorial revisions and re-read continuously

Revise `book/chapters/<section-slug>.typ` to resolve every substantive finding (preferring cuts and generalizations over appended caveats), sync `book/state/reader-baton.md`, re-read the edited section continuously to make sure revision fixes did not introduce new defensive hedges or choppy sentences, and run:

```bash
python3 tools/validate_sources.py
python3 tools/check_prose.py --strict-abbreviations --check-budgets book/chapters/*.typ
```

**Completion criterion:** All substantive review findings are resolved and both validation scripts exit 0.

### 3. Render `144 PPI` PNG previews and visually inspect every page at `high` resolution

Compile the canonical PDF and fresh PNG page images:

```bash
rm -f book/build/page-*.png
~/.local/bin/typst compile book/main.typ book/build/<book-slug>.pdf
~/.local/bin/typst compile --format png --ppi 144 book/main.typ book/build/page-{p}.png
```

Inspect every rendered page (`page-1.png` through the final page) using `read_file` with `ImageOptions: { MediaResolution: "high" }`. Check specifically for:

- Page-1 balance, two-column flow, crisp MetaPost/line schematics with plain-English labels (zero overlapping wires, colliding columns, or clipped text), clean display equations staying inside single-column bounds, alternating footers, and clean `(License)` strings in *Sources and Attributions*.

Fix any layout blemish in `.typ` files, recompile, and re-inspect affected PNGs. Set `status: "drafted"` in `book/outline.yaml` and re-run `python3 tools/validate_sources.py`.

**Completion criterion:** Every rendered `144 PPI` PNG page has been visually verified at high resolution with zero typographic or schematic defects, `book/outline.yaml` marks the section `drafted`, and `python3 tools/validate_sources.py` exits 0.
