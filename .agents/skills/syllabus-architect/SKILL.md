---
name: syllabus-architect
description: Plan or restructure the v2.0 monograph. Trigger when editing state/syllabus_v2.json, state/dependency_weights.yaml or state/continuity_ledger.json, setting word budgets or pacing tiers, mapping benchmarks, figures and opinions to leaf subsections, or deciding whether new material belongs in the book.
---

# Syllabus Architect

Decide what each leaf subsection teaches, how much space it earns, and what evidence it needs, so that a drafting agent can write it from a fresh context.

## State files

| File | Holds |
|---|---|
| `state/syllabus_v2.json` | Chapter and leaf-subsection outline: budgets, tiers, benchmark IDs, figure specs, primary sources |
| `state/dependency_weights.yaml` | Pacing tier for each upstream subsection, and the downstream subsections that rely on it |
| `state/continuity_ledger.json` | Running addresses, reference-machine constants, code artifacts, testbed slots, completion status |
| `state/opinions.yaml` | Practitioner stances and their approval status |

Read all four before changing any of them. `book/outline.yaml` and `book/state/reader-baton.md` describe v1.0 and are frozen.

## 1. Score upstream subsections by what depends on them

Work backward. For each case study and profiling workflow, list the mechanisms a reader must already understand. Count how often each mechanism is needed, and assign a tier.

| Tier | Meaning | Expansion over v1.0 | Depth |
|---|---|---|---|
| 1 | Several later sections fail without it | 2x to 3x | Full mechanism, worked example, empirical evidence |
| 2 | Supports one or two later sections | 1.3x to 1.5x | Mechanism and evidence |
| 3 | Reference mechanics | Keep v1.0 length | Direct explanation |

Tier 1 covers VIPT set bits and power-of-two strides, miss slots and Little's Law, ownership reads and store buffers, non-inclusive L3 and directories, page-cache eviction and TLB shootdowns, frontend stalls, and aliasing barriers.

A subsection with an empty `downstream_consumers` list is Tier 3 or gets cut. Do not raise a tier because the topic is interesting.

**Done when** every subsection has a tier and names its downstream consumers.

## 2. Budget leaf subsections

- Each leaf subsection gets 800 to 1,600 words and one main idea, because one agent drafts it in one context.
- Split a leaf that needs two thought experiments. Merge a leaf that cannot reach 800 words without repetition. Tier 3 leaves may be merged into a neighbor.
- A budget is a ceiling. Unused words stay unused.
- Estimate pages from measured v1.0 density, and count figures, listings and tables separately from prose.
- The whole book lands around 88 pages at 10.2pt body text and 0.56em leading, under a 54,000-word prose ceiling. If the total falls short, look for missing scope or a missing measurement. Never raise budgets to reach a page count.

**Done when** the budgets sum to the target range and no leaf falls outside 800 to 1,600 words without a stated reason.

## 3. Attach evidence to each leaf

For each leaf, fill in:

- `benchmarks`: IDs defined in `bench-runner`. A performance claim with no benchmark needs a citation or an explicit model calculation.
- `figures`: at most one schematic and one plot for most leaves. Say what the reader learns from each. If a sentence would do, drop the figure.
- `primary_sources`: BibTeX keys or manual sections. Wikipedia is never listed.
- Opinions: match by `chapter` and `subsection` in `state/opinions.yaml`. One verdict per leaf is usual, and two is the limit. When a title differs between the two files, the syllabus wins and the opinion's `subsection` changes to match.
- `v1_source_mapping`: the v1.0 passages this leaf keeps, rewrites or replaces.

A plot appears in the plan only if one of the hosts can produce it. Neither test machine supports MTE, SEV-SNP or TDX, so the security chapter relies on published measurements.

**Done when** a drafting agent could start from the syllabus entry without asking a question.

## 4. Keep the continuity ledger current

After each leaf passes its gates, record its status, word count, figures, linked benchmarks and clean-room check.

- Use the running example first: virtual `0x7F1234606A9C`, physical `0x123456A9C` (64-set L1d: tag `0x123456`, set 42, line offset 28, 4 KiB page offset `0xA9C`; 256-set L1d on 16 KiB pages: tag `0x048D15`, set 170, line offset 28, 16 KiB page offset `0x2A9C`). Introduce a new address only when this one cannot show the effect, and record why.
- Extend the existing code artifacts (`quote` to `compact`, `packed` to `padded`, the `edge` arena, `record`, `blocked`, `gather`) into the assembly and profiling chapters.
- `padded` names two things in v1.0: a struct in the coherence chapter and a matrix row type inside `blocked`. Qualify it in the ledger and in prose.
- Set 42 holds for a 64-set L1. A cache with 256 sets, as 16 KiB pages allow, selects a different set for the same address. State the geometry with the set number.

**Done when** the ledger matches the compiled book.

## 5. Refuse fluff

Reject any proposed content that is:

- A raw header, struct dump, or `--help` listing
- A catalog of command flags or sysctl settings without a decision attached
- A full `main()` or benchmark harness, which belongs in `benchmarks/`
- A second example of a point already made
- A product history or a list of model numbers
- A section whose only purpose is to announce another section

The test: after reading it, what can the reader predict, calculate, debug or decide that they could not before? No answer means no space.

## Gates

At Gate 1, stop after the syllabus, tiers, opinions and ledger are ready for human review. Change no chapter prose before approval. After approval, a change to scope, tier or budget goes into the state files first and into the manuscript second.

## Validate

```bash
python3 -c '
import json, yaml
json.load(open("state/syllabus_v2.json"))
json.load(open("state/continuity_ledger.json"))
yaml.safe_load(open("state/dependency_weights.yaml"))
yaml.safe_load(open("state/opinions.yaml"))
print("state files parse")'
```
