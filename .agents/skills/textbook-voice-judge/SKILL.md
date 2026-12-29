---
name: textbook-voice-judge
description: Critique a drafted monograph section with an independent high-reasoning reader judge using avoid-ai-writing and visually verify 144 PPI rendered PNG pages. Trigger after drafting or revising book/chapters/<slug>.typ to audit research-paper voice, avoid-ai-writing catalog rules, napkin-math precision, and two-column Typst layout.
---

# Textbook Voice Judge

Every section passes an independent fresh-context editorial & `avoid-ai-writing` critique plus a page-by-page `144 PPI` visual PNG inspection before its status becomes `drafted`.

## Procedure

### 1. Run an independent fresh-context Voice, Paper-Style, & `avoid-ai-writing` Judge

Dispatch a read-only review task across a real context boundary:

- **Preferred (T3 orchestrator available)**: Call `delegate_task` with `role: "review"`, `mode: "async"`, and an explicit high-reasoning model target such as `target: { providerInstanceId: "antigravity", model: "gemini-4-neon", options: { thought_level: "high" } }` (following `orchestrator_capabilities` and waiting on reactive wakeup without polling).
- **Fallback (standalone harness)**: Call `invoke_subagent` using the built-in `research` subagent.

Instruct the judge not to edit files or spawn subagents, to read `.agents/skills/avoid-ai-writing/SKILL.md`, `.agents/skills/avoid-ai-writing/references/patterns.md`, `book/state/reader-baton.md`, the trailing ~600 words of Section `N-1`, `book/chapters/<section-slug>.typ` (plus any human reference paper pages specified for pacing/style comparison), and to deliver an unsparing line-referenced critique across five axes:

1. **Research-paper voice, seam continuity, & concept-first linking**: Matches the direct, unpretentious, candid research-paper register from the opening exemplar through the current section, opening without acknowledgment-loop recaps and reconciling all numbers across sections. Flag every bare section-number dependency or catalog (`"as noted in Section 1.2"`, `"Sections 2 through 5 and Section 7"`, `"Section 5 covers X. Section 6 covers Y."`): prose must connect ideas by naming the concepts and showing how they combine or build on one another, reserving a quiet parenthetical pointer like `(Section 8)` strictly for an explicit skip-ahead target after naming the concept.
2. **Full `avoid-ai-writing` P0/P1/P2 audit**: Audits judgment-only catalog rules alongside `detect.js`—catching bold overuse, list-label periods, hollow intensifiers (`actually`), mannered metaphors, aphorism formulas, negative-parallelism crutches, narrated candor, or treadmill repetition.
3. **Gentle 0-to-100 ramp**: Plain motivation and centered display equations precede terminology; dense subsections end with reassuring checkpoints; zero premature buzzword dumps belonging to later sections.
4. **Technical, equation, & diagram accuracy**: Audits every power-of-two, timing tuple, table row, display equation, and circuit/waveform label.
5. **Word budget & pacing**: Identifies specific passages to tighten if any subsection drags.

**Completion criterion:** Fresh-context judge completes and returns concrete, line-numbered findings.

### 2. Apply editorial revisions and re-verify automated gates

Revise `book/chapters/<section-slug>.typ` to resolve every substantive finding, sync `book/state/reader-baton.md` if any numbers or promises shifted, and run:

```bash
python3 tools/validate_sources.py
python3 tools/check_prose.py book/chapters/*.typ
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

- Page-1 balance: centered serif title/author/date, single-column indented Abstract, immediate two-column Section 1 start, and clean spacing between Column-1 footnotes and the framed bottom-left license box.
- Two-column flow & floats: crisp single-column circuit/MetaPost schematics (`radius: 0pt`, clean shadows, sharp arrowheads) and full-width `scope: "parent"` timing waveforms, with zero overlapping wires, colliding table columns, or clipped text.
- Running rules, alternating odd/even three-part footers (generous spacing between `Version` and right-aligned `Title`), display-math width inside single columns, and clean `(License)` strings in *Sources and Attributions*.

Fix any layout blemish in `.typ` files, recompile, and re-inspect affected PNGs. Set `status: "drafted"` in `book/outline.yaml` and re-run `python3 tools/validate_sources.py`.

**Completion criterion:** Every rendered `144 PPI` PNG page has been visually verified at high resolution with zero typographic or schematic defects, `book/outline.yaml` marks the section `drafted`, and `python3 tools/validate_sources.py` exits 0.
