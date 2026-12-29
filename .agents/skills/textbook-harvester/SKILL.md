---
name: textbook-harvester
description: Harvest license-verified open human explanations and clean-room factual briefs into book/sources/<chapter>.yaml. Trigger before authoring any chapter, when auditing upstream SPDX licenses for adapt_prose compatibility, or when extracting facts_only briefs from All-Rights-Reserved references via an isolated clean-room subagent.
---

# Textbook Harvester

Ground every chapter in how real human educators motivate and explain ideas while enforcing strict copyright and license boundaries. LLMs drafting purely from model weights drift toward dry datasheet summaries or generic filler; reading verified open-licensed human explanations first anchors natural pacing, concrete motivating puzzles, and candid practitioner caveats.

## Two Source Modes

| Mode | Eligible upstream licenses (for a `CC-BY-SA-4.0` book) | Who reads the raw source | What enters `book/sources/<chapter>.yaml` | Back-matter credit |
|---|---|---|---|---|
| `adapt_prose` | Verified `CC0-1.0`, `CC-PDDC`, `MIT`, `BSD-2-Clause`, `BSD-3-Clause`, `ISC`, `Apache-2.0`, `CC-BY-3.0`, `CC-BY-4.0`, `CC-BY-SA-3.0`, `CC-BY-SA-4.0` (narrower for `CC-BY-4.0` or `MIT` books; enforced by `tools/validate_sources.py`) | Harvester / author directly | Human explanatory arcs, motivating examples, worked calculation framing, candid footnote caveats, and `attribution_text` | Rendered automatically in *Sources and attributions* |
| `facts_only` | `All Rights Reserved`, proprietary vendor manuals, `CC-BY-NC-*`, `CC-BY-ND-*`, `GPL-*`, or unverified works | **Isolated read-only Clean-Room Analyst subagent only** | Bare unprotected physical/mathematical mechanisms, standard constants/formulas, and neutral structural pacing notes (`attribution_text` omitted) | Omitted (zero expression adapted) |

## Procedure

### 1. Inspect chapter requirements and license constraints

Read `book/outline.yaml` for the target `<chapter-slug>` (`sections`, `ramp_0_to_100`, `reader_goal`) and `book.licenses.prose_and_figures.spdx`.

**Completion criterion:** Target sections, core teaching puzzles, and the book's prose SPDX allowlist are identified.

### 2. Discover, verify, and read open-licensed human explanations (`adapt_prose`)

Search and read primary human-authored open textbooks, project manuals, handbooks, and encyclopedia articles covering the chapter's sections:

1. **Verify the primary license source first**: fetch the repository `LICENSE` file, GitHub license metadata, or explicit copyright page and record its exact URL in `license_verified_at`. Treat any `NC` (NonCommercial), `ND` (NoDerivatives), `GPL-2.0-only`, or unstated license as ineligible for `adapt_prose`.
2. **Read the human prose body** (beyond abstracts or search snippets) and extract into `explanatory_insights`:
   - How the human author motivates the problem before naming jargon.
   - Concrete worked numbers, contrast cases, and candid practitioner caveats suitable for unifying into the book's single voice.
3. Write a complete `attribution_text` naming authors, work title, canonical URL, and license.

**Completion criterion:** At least one verified `adapt_prose` human source is read in full, and every planned section of the chapter is informed by verified sources.

### 3. Enforce the Two-Agent Clean-Room Boundary on restricted works (`facts_only`)

Whenever an `All Rights Reserved` or license-incompatible work holds essential technical accuracy or structural pacing value, keep the chapter author context unexposed to its text:

1. Dispatch an isolated read-only built-in `research` subagent (**Clean-Room Factual Analyst**) with explicit instructions to read the restricted pages and return *only*:
   - Bare, unprotected factual mechanisms, equations, and standard specification values.
   - High-level neutral pedagogical observations (such as where a reassurance checkpoint helps readers after low-level mechanics).
   - Zero verbatim quotes, zero paraphrased sentences, zero distinctive analogies or toy examples, and zero descriptions of original diagram geometry.
2. Record the subagent's sanitized brief under `mode: "facts_only"` with explicit `"Two-Agent Clean-Room"` provenance in `explanatory_insights` and no `attribution_text`.

**Completion criterion:** Every restricted reference consulted was read exclusively by an isolated read-only `research` subagent and recorded with zero quoted phrases of six or more words.

### 4. Write `book/sources/<chapter-slug>.yaml` and pass validation

Save `book/sources/<chapter-slug>.yaml` following the repository schema (`chapter`, `title`, `sources` list with `id`, `mode`, `title`, `authors`, `year`, `url`, `license`, `license_verified_at`, `sections_informed`, `explanatory_insights`, and `attribution_text` on `adapt_prose`) and run:

```bash
python3 tools/validate_sources.py --chapter <chapter-slug>
python3 tools/validate_sources.py
```

**Completion criterion:** `python3 tools/validate_sources.py` exits 0 with zero errors across the repository.
