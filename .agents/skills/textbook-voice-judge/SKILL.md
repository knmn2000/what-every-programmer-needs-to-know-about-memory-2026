---
name: textbook-voice-judge
description: Critique a drafted textbook chapter with an independent high-reasoning reader judge and visually verify rendered PNG pages. Trigger after drafting or revising book/chapters/<chapter>.typ to audit seam continuity, 0-to-100 ramp, human warmth, napkin-math precision, and 144 PPI Typst layout before marking a chapter drafted.
---

# Textbook Voice Judge

Every chapter passes an independent fresh-context editorial critique and a page-by-page visual PNG inspection before its status becomes `drafted`. An author context that just wrote 3,500 words is blind to its own subtle arithmetic jumps, bullet repetition, and line-wrap collisions; a fresh high-reasoning reader catches them immediately.

## Procedure

### 1. Run an independent fresh-context Voice & Reader Judge

Dispatch a read-only review task across a real context boundary:

- **Preferred (T3 orchestrator available)**: Call `delegate_task` with `role: "review"`, `mode: "async"`, and an explicit high-reasoning model target such as `target: { providerInstanceId: "antigravity", model: "gemini-4-neon", options: { thought_level: "high" } }` (following `orchestrator_capabilities` and waiting on reactive wakeup without polling).
- **Fallback (standalone harness)**: Call `invoke_subagent` using the built-in `research` subagent.

Instruct the judge not to edit files or spawn subagents, to read `book/state/reader-baton.md`, the trailing ~600 words of Chapter `N-1`, `book/chapters/<chapter-slug>.typ` (plus any human pacing benchmark pages specified for the project), and to deliver an unsparing line-referenced critique across five axes:

1. **Cross-chapter seam & numeric continuity**: Picks up cleanly from Chapter `N-1` without repeating settled explanations or introducing unreconciled numbers across chapters.
2. **Gentle 0-to-100 ramp**: Concrete puzzles and `#envelope-calc` boxes precede terminology; zero premature buzzword dumps belonging to later chapters.
3. **Human whiteboard warmth vs. AI cadence**: Flags bold-lead-in bullet fatigue, synthetic LLM idioms, excessive bolding, backtick-speckled prose acronyms, or dry datasheet passages, with concrete rewrite directions in natural prose.
4. **Technical & napkin-math precision**: Audits every power-of-two, unit conversion, and multi-component sum across body prose, `#envelope-calc` boxes, diagrams, and footnotes.
5. **Word budget & pacing**: Identifies specific passages to tighten if the draft exceeds `target_words` or drags.

**Completion criterion:** Fresh-context judge completes and returns concrete, line-numbered findings.

### 2. Apply editorial revisions and re-verify prose gates

Revise `book/chapters/<chapter-slug>.typ` to address every technical, structural, and voice finding from the judge. Sync `book/state/reader-baton.md` if any numeric framing or forward promise changed, then run:

```bash
python3 tools/validate_sources.py
python3 tools/check_prose.py book/chapters/<chapter-slug>.typ
```

**Completion criterion:** All substantive review findings are resolved and both validation scripts exit 0.

### 3. Render `144 PPI` PNG previews and visually inspect every new page

Compile the canonical PDF and fresh PNG page images:

```bash
rm -f book/build/page-*.png
~/.local/bin/typst compile book/main.typ book/build/<book-name>.pdf
~/.local/bin/typst compile --format png --ppi 144 book/main.typ book/build/page-{p}.png
```

Inspect the Table of Contents page, every page of the newly drafted chapter, and the *Sources and attributions* pages using `read_file` (with `ImageOptions: { MediaResolution: "high" }` on every page containing a diagram or `#envelope-calc` box). Check for:

- Equal heights and aligned spines across multi-panel vector diagrams, with zero clipped, hyphenated, or overlapping labels.
- Clean page breaks (no orphaned single lines, awkward split callouts, or colliding footnote dividers).
- Accurate chapter numbering and clean formatting in *Contents* and *Sources and attributions*.

If any visual defect appears, fix `book/chapters/<chapter-slug>.typ` or `book/template.typ`, recompile both PDF and PNGs, and re-inspect the affected pages. Finally, set the chapter's `status: "drafted"` in `book/outline.yaml` and re-run `python3 tools/validate_sources.py`.

**Completion criterion:** Every rendered PNG page of the chapter, TOC, and attributions has been visually inspected with zero typographic or diagram defects, `book/outline.yaml` marks the chapter `drafted`, and `python3 tools/validate_sources.py` exits 0.
