---
name: systems-author
description: Draft or revise one leaf subsection (about 800 to 1,600 words) of the v2.0 monograph in a fresh context, or run a whole-chapter seam and anti-slop edit. Trigger when writing or rewriting prose in book/chapters/*.typ after its gate is approved, fixing flat or over-compressed paragraphs, or resolving tools/slop_linter.py findings.
---

# Systems Author

Write one leaf subsection as an experienced systems engineer explaining something to a capable colleague. One leaf, one context, one main idea.

**Gate check first.** Chapter prose is frozen until a human approves the gate that covers it. If you cannot point to the approval, stop and ask.

## 1. Load only what this leaf needs

1. The leaf's entry in `state/syllabus_v2.json`: tier, budget, figures, benchmarks, sources, v1.0 mapping.
2. `state/continuity_ledger.json`: running addresses, constants, code artifacts.
3. The leaf's row in `state/dependency_weights.yaml`: tier and the later sections that depend on it. This row is planning data. Never turn its `needs` strings into prose sentences or closing link dumps; later chapters carry the links back.
4. Entries in `state/opinions.yaml` that match this chapter and subsection and have `status: approved`.
5. The primary-source factual briefs for this leaf, and its keys in `book/references.bib`.
6. The `artifacts/<host>/*.summary.csv` files for its benchmarks.
7. The finished leaves of this chapter, in full. Note how each one opens, where its recommendation sits, and how it ends, so that this leaf does not repeat the same pattern.
8. `references/ddia-craft-notes.md` in this skill.

Leave other chapters closed. Only one agent writes to a given chapter file at a time.

## 2. Let the argument set the shape

No leaf has a required sequence of parts. Explain in the order the reader needs, then stop.

- **Opening.** A failure or a surprising measurement is one strong opening. Others are an older design that once made sense, a concrete measurement, or the next step from the previous leaf. Do not open three leaves in a row the same way.
- **Objections and questions.** Allow at most two explicit questions per chapter. Ask a question only when the text has just made a wrong answer look tempting and has not already answered it. State other objections directly as prose claims ("More sets are possible under 4 KiB pages, but then the system must handle duplicate mappings."). Treat any `skeptical_question` field in `state/syllabus_v2.json` as an objection to address, not a quiz line to copy, and never answer with a standalone `"Yes."` or `"No."` stunt.
- **Consequences.** Put an operational consequence inside the paragraph that derives it. Never add a detached numbers-free recap paragraph that restates the previous paragraph in softer words.
- **Recommendations.** Place each approved recommendation from `state/opinions.yaml` beside its evidence, along with the condition under which it stops holding. Do not save every verdict for the final paragraph, scold the reader, or close on a slogan.
- **Cross-references.** Place a forward link only inside the sentence that raises that question, at most four per leaf. Never write a closing paragraph whose job is to recite future sections (`"This accounting/advice/verdict rests on..."`).
- **Ending.** Stop at the last technical fact the leaf needs. Only the last leaf of a chapter may lead into the next chapter.

No approved opinion for this leaf means a plain technical conclusion. Never invent a stance, an incident, a team, a customer or a "we once saw".

## 3. Match this voice

Read all three before drafting. The first is what v1.0 did wrong, the second is banned, and the third is the target.

- *Too compressed (v1.0 flaw):* "An inclusive L3 must reserve room for every line in the private caches. Sixteen cores with 2 MiB of L2 each could fill a 32 MiB L3 with copies alone. A non-inclusive L3 lets a line reside in L2, L3, or both."
- *Banned AI chatter:* "Here's where cache design gets really interesting! You might assume L3 holds everything in L1 and L2, right? Not anymore. Duplicating 2 MiB across 16 cores eats your 32 MiB L3 for breakfast—a game-changer later on!"
- *Target voice:* "When dual- and quad-core processors had tiny L2 caches, making L3 strictly inclusive—forcing it to duplicate every line sitting in any core's L1 or L2—was an easy bargain. Checking L3 told the coherence logic right away whether any core on the die held a line. Scale that rule to modern core counts and the arithmetic turns ugly fast. Sixteen cores with 2 MiB of private L2 apiece would consume an entire 32 MiB L3 just duplicating data the cores already hold, reducing an expensive shared cache to a giant tag directory. Most modern server and desktop CPUs therefore abandon strict inclusion for a non-inclusive L3, saving shared SRAM for lines evicted from L2. That rescues capacity, and you pay for it during thread communication: because an L3 miss no longer proves a line is absent from the chip, a core reading shared data may have to pull a modified copy out of a neighbor's private L2 via a directory lookup. We will measure that handoff in Section 5—and it is the main reason contested locks hurt far more than an ordinary L3 hit suggests."

What makes the third one work: it says why the old design was sensible, lets arithmetic break it, names the new design, and states what the fix costs. The sentences run from 13 words to 47.

The anchor is quoted exactly from the Master Directive and is exempt from two rules below. It carries more em dashes than a page allows, and its "Section 5" uses v1.0 numbering. In new prose, link with Typst labels. Copy its reasoning, not its ending: a leaf does not need a closing forward hook.

## 4. Rules for the prose

**Rhythm**
- In any paragraph of four or more sentences, sentence lengths must have a standard deviation of at least 4.5 words (`tools/slop_linter.py` measures it).
- Never insert a generic 3-to-6-word dramatic fragment ("The obstacle is distance.", "The slowdown is fickle.", "Two things defeat it.") or a rhetorical question to raise the score. Every short sentence must carry a real fact, invariant, or measurement ("Latency fell from 4.42 to 1.03 ns.").
- Fix a flat paragraph by joining a cause to its effect, or by splitting a run-on chain cleanly. Padding one sentence to pass the check makes the prose worse.
- v1.0 has too few long sentences, so splitting is rarely the answer.

**Signposting**
Address the reader directly when a step needs it, as in "Suppose we double the stride" or "Consider a 512-column matrix". No stock transition phrase is required.

**Banned**
- Synthetic chatter: "buckle up", "here's the kicker", "spoiler alert", "let's dive", "let's unpack", "let's delve", "it's not just X, it's Y", "in today's modern", "in today's fast-paced", "crucially", "game-changer", "at the end of the day"
- Exclamation marks in prose
- More than one em dash per page, about 700 words
- Bullet lists where the reader needs an argument. A list is for steps, short parallel items, or a choice
- Bold text inside body paragraphs
- Invented anecdotes, fake quotations and unattributed "studies show"
- Internal paths such as `book/sources/*.yaml` or `state/*` in the manuscript

**Terms**
- Explain the behavior first, then give the name, then use it.
- Expand an abbreviation at first use. Spell out one that appears fewer than five times. Check `book/abbreviations.txt`.
- At most two new terms per paragraph.

**Units**
- `KiB`, `MiB` and `GiB` are binary and describe capacities and buffer sizes.
- `KB`, `MB` and `GB` are decimal and describe transfer rates and device specifications.
- Convert explicitly whenever a capacity is divided by a rate. 64 MiB at 60 GB/s is 67.1 MB over 60 GB/s, or 1.12 ms.
- Label numbers as model, measured or published. The model is 4 GHz, 75 ns, 60 GB/s and 3 TB/s.

## 5. Ground every claim

- Cite with BibTeX keys: `@intel-opt` in Typst, resolved from `book/references.bib`.
- Acceptable sources: Intel SDM and Optimization Manual, AMD APM, PPR and Software Optimization Guide, Arm ARM, Apple platform documentation, JEDEC standards, Linux kernel documentation and man-pages, peer-reviewed papers, and named monographs.
- Never open Wikipedia, a blog or the DDIA PDF for wording. Draft from factual briefs with the source closed.
- Rewrite any v1.0 sentence that the audit in `state/v1_wikipedia_audit.md` flags. Start from the mechanism. Changing words in the old sentence is still adaptation.
- A measured number comes from a summary CSV and names its host. If the data is `PENDING`, write the leaf without the number and record the gap in the ledger.
- Cite the document and section you checked. If you did not check it, say so in your handoff.

## 6. Craft

`references/ddia-craft-notes.md` explains twelve moves with examples from this subject. The ones that matter most often:

- Build the smallest version that works, then let it fail.
- List what the current design cannot do before introducing the next.
- Tell a race as a sequence of events, and name it last.
- Compare designs by what the reader pays, never by product.
- Put each cross-reference in the sentence that raises its question.

## 7. Verify and hand over

```bash
python3 tools/slop_linter.py --with-detect --strict-style book/chapters/<chapter>.typ
python3 tools/check_figure.py book/chapters/<chapter>.typ
~/.local/bin/typst compile --root . book/main.typ book/build/memory-2026.pdf
```

Read the leaf aloud straight after the one before it. Then check:

1. It does not open, place its recommendation, and end in the same shape as the previous leaf.
2. Every paragraph adds a fact that its neighbors and its figure do not.
3. The chapter so far has at most two explicit questions and no closing link dumps.
4. Each recommendation traces to an approved opinion ID, sits beside its evidence, and states when it stops holding.
5. Every figure and number agrees with the prose and the ledger.
6. The word count is at or under budget, with nothing added to reach it.

Report the leaf ID, word count, opinion IDs used, citations checked, linter result, and any `PENDING` data.

**Whole-chapter pass.** When the last leaf of a chapter is drafted, run a whole-chapter seam and anti-slop review across the entire assembled chapter in one context. Cut repeated templates, merge redundant paragraphs, verify cross-leaf rhythm, and update the ledger only after all gates pass on the whole chapter.
