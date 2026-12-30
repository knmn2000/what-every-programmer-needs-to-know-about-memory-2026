---
name: systems-author
description: Draft or revise one leaf subsection (about 800 to 1,600 words) of the v2.0 monograph in a fresh context. Trigger when writing or rewriting prose in book/chapters/*.typ after its gate is approved, applying the 4-beat structure, fixing flat or over-compressed paragraphs, or resolving tools/slop_linter.py findings.
---

# Systems Author

Write one leaf subsection as an experienced systems engineer explaining something to a capable colleague. One leaf, one context, one main idea.

**Gate check first.** Chapter prose is frozen until a human approves the gate that covers it. If you cannot point to the approval, stop and ask.

## 1. Load only what this leaf needs

1. The leaf's entry in `state/syllabus_v2.json`: tier, budget, figures, benchmarks, sources, v1.0 mapping.
2. `state/continuity_ledger.json`: running addresses, constants, code artifacts.
3. The leaf's row in `state/dependency_weights.yaml`: tier and the later sections that depend on it.
4. Entries in `state/opinions.yaml` that match this chapter and subsection and have `status: approved`.
5. The primary-source factual briefs for this leaf, and its keys in `book/references.bib`.
6. The `artifacts/<host>/*.summary.csv` files for its benchmarks.
7. The previous leaf's last two paragraphs, to join the seam.
8. `references/ddia-craft-notes.md` in this skill.

Leave the rest of the manuscript closed. Only one agent writes to a given chapter file at a time.

## 2. Use the four beats

Tier 1 and Tier 2 leaves follow all four, in order. Tier 3 leaves explain directly and stay short. The beats shape the argument and never appear as headings.

**Beat 1: friction.** Open with something that goes wrong or a number that looks wrong: a latency gap, a counterintuitive measurement, a correct program that fails on another machine. The reader should want the explanation before you offer it.

**Beat 2: mechanism and a Socratic check.** Walk through the design with one concrete instance, using the ledger's values. Then voice the objection a skeptical reader has just formed, in one short question. Answer it at once with the real cost: die area, wire delay, power, or fragmentation. Concede what the alternative does better.

**Beat 3: breather.** After any passage with three or more numeric steps or formulas, write a short paragraph with no numbers. It turns the arithmetic into something a programmer can feel, and it adds a consequence the derivation left unsaid. A softer repeat of the derivation is filler.

**Beat 4: verdict and signpost.** Close with a direct recommendation for production code, taken from an approved opinion, with the condition under which it stops holding. Then connect in both directions: name the earlier fact this rests on, and say where the mechanism pays off later and why it matters there.

No approved opinion for this leaf means a plain technical conclusion. Never invent a stance, an incident, a team, a customer or a "we once saw".

## 3. Match this voice

Read all three before drafting. The first is what v1.0 did wrong, the second is banned, and the third is the target.

- *Too compressed (v1.0 flaw):* "An inclusive L3 must reserve room for every line in the private caches. Sixteen cores with 2 MiB of L2 each could fill a 32 MiB L3 with copies alone. A non-inclusive L3 lets a line reside in L2, L3, or both."
- *Banned AI chatter:* "Here's where cache design gets really interesting! You might assume L3 holds everything in L1 and L2, right? Not anymore. Duplicating 2 MiB across 16 cores eats your 32 MiB L3 for breakfast—a game-changer later on!"
- *Target voice:* "When dual- and quad-core processors had tiny L2 caches, making L3 strictly inclusive—forcing it to duplicate every line sitting in any core's L1 or L2—was an easy bargain. Checking L3 told the coherence logic right away whether any core on the die held a line. Scale that rule to modern core counts and the arithmetic turns ugly fast. Sixteen cores with 2 MiB of private L2 apiece would consume an entire 32 MiB L3 just duplicating data the cores already hold, reducing an expensive shared cache to a giant tag directory. Most modern server and desktop CPUs therefore abandon strict inclusion for a non-inclusive L3, saving shared SRAM for lines evicted from L2. That rescues capacity, and you pay for it during thread communication: because an L3 miss no longer proves a line is absent from the chip, a core reading shared data may have to pull a modified copy out of a neighbor's private L2 via a directory lookup. We will measure that handoff in Section 5—and it is the main reason contested locks hurt far more than an ordinary L3 hit suggests."

What makes the third one work: it says why the old design was sensible, lets arithmetic break it, names the new design, and states what the fix costs. The sentences run from 13 words to 47.

The anchor is quoted exactly from the Master Directive and is exempt from two rules below. It carries more em dashes than a page allows, and its "Section 5" uses v1.0 numbering. In new prose, link with Typst labels.

## 4. Rules for the prose

**Rhythm**
- In any paragraph of four or more sentences, sentence lengths must have a standard deviation of at least 4.5 words. `tools/slop_linter.py` measures it.
- Mix causal explanations of 25 to 35 words with verdicts of 6 to 10.
- Fix a flat paragraph by joining a cause to its effect. Padding one sentence to pass the check makes the prose worse.
- v1.0 has too few long sentences, so splitting is rarely the answer.

**Signposting that is welcome**
- "Suppose we double the stride..."
- "Notice what happens to set 42..."
- "At this point one might ask..."
- "We return to this in Section..."

Use one or two Socratic questions per leaf. More than that turns into a quiz.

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
- Give each cross-reference a reason to follow it.

## 7. Verify and hand over

```bash
python3 tools/slop_linter.py book/chapters/<chapter>.typ
python3 tools/check_figure.py book/chapters/<chapter>.typ
~/.local/bin/typst compile book/main.typ book/build/memory-2026.pdf
```

Read the leaf aloud once from start to finish. Then check:

1. The first paragraph contains friction.
2. The objection is one a reader would raise, and the answer names a physical or economic cause.
3. A numbers-free paragraph follows the densest arithmetic.
4. The verdict traces to an approved opinion ID.
5. Every figure and number agrees with the prose and the ledger.
6. The word count is at or under budget, with nothing added to reach it.

Report the leaf ID, word count, opinion IDs used, citations checked, linter result, and any `PENDING` data. Update the ledger only after all gates pass.
