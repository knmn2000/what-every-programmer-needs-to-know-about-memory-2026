# AGENTS.md

Repository rules for authoring long-form technical monographs and textbooks that exceed a single context window while reading as one human systems author.

## Architecture boundary

- **Domain-agnostic engine (`.agents/skills/textbook-*/SKILL.md`, `.agents/skills/avoid-ai-writing/`, `tools/*.py`)**: Reusable across any technical monograph or textbook (`30k–300k+` words). Keep `textbook-*` skills and `tools/*.py` free of subject-specific assumptions.
- **Monograph instance (`book/`, `LICENSE-TEXT`, `LICENSE-CODE`)**: Holds all subject-specific prose, MetaPost/circuit/waveform vector schematics, outline contracts, harvested sources, and cross-section state. Currently houses *"What Every Programmer Needs to Know About Memory in 2026"* by Karan Mannan in classic two-column research-paper format.
- **Build artifacts (`book/build/`)**: Gitignored binary/preview directory (`memory-2026.pdf`, `page-*.png`, `packets/*.md`). Keep rendered artifacts on disk for visual inspection; never commit `book/build/` to git.

## Agent & orchestration invariants

- **Zero custom agent definitions**: Never create `.agents/agents/` or add custom fields (`model`, `is_background`, `subagent_type`) to skill frontmatter. Every `.agents/skills/*/SKILL.md` frontmatter contains `name` and `description` only.
- **Cross-context subagent dispatch**: Cross context boundaries (corpus map-digests, Clean-Room Factual Analyst, Voice & Reader Judge) exclusively via built-in subagents (`research`, `self`) or T3 `delegate_task` targeting an explicit high-reasoning model (e.g., `providerInstanceId: "antigravity"`, `model: "gemini-4-neon"`, `options: { "thought_level": "high" }`). Run at most 2 subagents concurrently.

## Authoritative monograph state

- [`book/outline.yaml`](book/outline.yaml): Single source of truth for paper metadata, layout format (`two-column-research-paper`), dual licenses (`CC BY-SA 4.0` prose/figures in `LICENSE-TEXT`; `MIT` code/scripts in `LICENSE-CODE`), editorial principles, section word budgets, 0-to-100 ramps, and `planned` / `drafted` status.
- [`book/state/reader-baton.md`](book/state/reader-baton.md): Compact plain-prose Cross-Section Narrative Baton (<1,800 words) tracking earned reader mental model, active simplifications to unpack next, open forward promises, and paper voice/visual guardrails. Never turn this file into a dictionary glossary.
- `book/sources/<section-slug>.yaml`: Per-section manifest separating verified open-licensed human explanations (`adapt_prose`, auto-credited in *Sources and Attributions* by `book/template.typ`) from isolated Two-Agent Clean-Room briefs (`facts_only`, stripped of all original phrasing, analogies, and quotes).

## Skills (authoring & anti-AI-writing pipeline)

- **Bootstrap or restructure a monograph** -> [`.agents/skills/textbook-architect/SKILL.md`](.agents/skills/textbook-architect/SKILL.md): Map-digest oversized reference corpora into `book/state/digests/`, design progressive 0-to-100 section contracts in `book/outline.yaml`, initialize two-column `book/template.typ` and `book/state/reader-baton.md`, or establish Section 1 as the Voice Exemplar.
- **Harvest and license-check section sources** -> [`.agents/skills/textbook-harvester/SKILL.md`](.agents/skills/textbook-harvester/SKILL.md): Gather open-licensed human explanations (`adapt_prose`), route All-Rights-Reserved or incompatible works through an isolated read-only Clean-Room Analyst subagent (`facts_only`), and populate `book/sources/<section-slug>.yaml`.
- **Draft a continuous section and advance the baton** -> [`.agents/skills/textbook-chapter-author/SKILL.md`](.agents/skills/textbook-chapter-author/SKILL.md): Compile an O(1) Baton Packet, author `book/chapters/<section-slug>.typ` in continuous two-column research-paper style with MetaPost/circuit/waveform schematics, display equations, and thin-ruled tables, verify with `avoid-ai-writing`, and update `book/state/reader-baton.md`.
- **Audit and strip AI writing patterns** -> [`.agents/skills/avoid-ai-writing/SKILL.md`](.agents/skills/avoid-ai-writing/SKILL.md): Authoritative pattern catalog (`references/patterns.md`) and deterministic Node detector (`scripts/detect.js`) eliminating AI vocabulary, bold/list-label habits, acknowledgment loops, hollow intensifiers, and mannered aphorisms.
- **Critique voice and visually inspect pages** -> [`.agents/skills/textbook-voice-judge/SKILL.md`](.agents/skills/textbook-voice-judge/SKILL.md): Run a fresh-context high-reasoning Voice & Reader Judge against `avoid-ai-writing` and reference paper pacing, revise, and visually inspect `144 PPI` PNG renders at high resolution before marking a section `drafted`.

## Verification & baton CLI tools

- **Validate licenses & clean-room manifests**: `python3 tools/validate_sources.py [--book-dir book] [--chapter <slug>]`
- **Compile bounded O(1) Baton Packet**: `python3 tools/compile_chapter_baton.py <section-slug> [--book-dir book] [--out book/build/packets/<slug>-baton.md]`
- **Run `avoid-ai-writing` (`detect.js`) & Typst paper linter**: `python3 tools/check_prose.py book/chapters/*.typ`
- **Compile monograph PDF & `144 PPI` page previews**: `~/.local/bin/typst compile book/main.typ book/build/memory-2026.pdf && ~/.local/bin/typst compile --format png --ppi 144 book/main.typ book/build/page-{p}.png`
