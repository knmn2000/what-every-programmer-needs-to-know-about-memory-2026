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
8. `book/chapters/02-main-memory.typ` (Section `2.2`) and `book/chapters/04-virtual-memory.typ` (Sections `4.2` and `4.5`) as the calibrated Beej+DDIA voice benchmark (with `9.1` and `9.3` as opening-hook examples only), plus `references/ddia-craft-notes.md` and `references/beej-craft-notes.md` in this skill.

Leave other chapters closed beyond the voice benchmark. Only one agent writes to a given chapter file at a time.

## 2. Four DDIA / OSTEP rules for human systems writing

Target working software engineers from new grads up to roughly 8 years of experience, in the mentor voice of Martin Kleppmann (*Designing Data-Intensive Applications*) and Remzi & Andrea Arpaci-Dusseau (*Operating Systems: Three Easy Pieces*). Keep 100% of verified technical precision by relocating secondary trivia rather than deleting it.

### Rule 1: The `0 -> 40 -> 80` complexity ramp + the `#footnote[...]` valve

- **Gear 1 (0 -> 40, Concrete Puzzle & Clean Base Model):** Open with a tangible code snippet, tiny experiment, object layout, or operational mystery, and explain the core mechanism cleanly with **zero** cross-vendor exceptions or spec edge cases.
- **Gear 2 (40 -> 80, Modern Hardware/OS Twist & Evidence):** Introduce the main 2026 mechanism that breaks naive intuition, backed by our live Host A plot or one primary empirical result.
- **Gear 3 (80 -> 100 -> `#footnote[...]` or Table):** Put die-width variants (`x4` vs. `x16`), internal kernel function paths (`kswapd_run() in mm/vmscan.c`, `FOLL_LONGTERM`), opt-in flags (`CUDA 13.0 enable_smem_spilling`), and protocol revision history (`MOESDIF rev 3.42`, `CDNA 1–3` vs. `CDNA 4` bank counts) into `#footnote[...]` or tables—never inside mid-sentence parentheticals during an explanation.

### Rule 2: Phenomenon first, silent `@citation` at the end (kill lit-review name-dropping)

Do not write like a PhD "Related Work" section reciting researcher names and server SKUs in the lead clause. Describe *what happens to the machine or program* first, place `@key` quietly at the end of the clause, and move benchmark harness SKUs to footnotes or captions. Never put `et al.` in body paragraphs (footnotes, captions, and tables only).

```text
[Calibration Diff A — Killing Academic Name-Dropping (Sec 7.2)]
BAD (current v2-preview):
  "In Crotty, Leis, and Pavlo's study on a 64-core AMD EPYC 7713 running Linux 5.11 with 100 GB of page cache over a 2 TB raw NVMe address space, 100 threads reading random 4 KiB blocks through mmap with MADV_RANDOM initially matched fio (O_DIRECT) at roughly 900,000 reads per second [56]."

GOOD (DDIA voice):
  "Memory-map a 2 TB file on a server with 100 GB of RAM and turn 100 threads loose reading random 4 KiB records. For the first 27 seconds, `mmap` looks effortless: it matches asynchronous direct NVMe I/O at roughly 900,000 reads per second with zero buffer-pool code. At second 27, the page cache fills. Throughput drops near zero for five seconds and recovers to only half the direct-I/O rate @crotty-2022.#footnote[Measured on a 64-core AMD EPYC 7713 running Linux 5.11 (`MADV_RANDOM` vs. `fio` `O_DIRECT`); across ten NVMe drives in software RAID 0, 20 mapped-reader threads trailed four asynchronous `fio` threads by roughly 20x @crotty-2022.]"

[Calibration Diff B — Killing Spec-Jargon Cliffs (Sec 6.3)]
BAD (current v2-preview):
  "ARMv8 Other-multi-copy atomic: ARM64 permits independent load-load and store-store reorderings in addition to store-load bypass, unless constrained by dependencies, barriers, or acquire/release instructions [15], [45]. (Other-multi-copy atomicity still guarantees that once a write becomes visible to any other core, no two external cores can observe different orders for that write.)"

GOOD (OSTEP/DDIA voice):
  "ARM64 goes further: beyond buffering stores, an ARM64 core may let two independent loads, or two independent stores, complete out of program order @arm-arm @pulte-arm-2018. In machine code (or C11 `memory_order_relaxed` atomics), if a producer stores `msg.len = 64` and then `ready = 1`, an x86-64 core drains those two stores in order. On ARM64, the `ready = 1` store can become visible to another core before `msg.len = 64` lands, so a consumer that reads `ready == 1` can still observe the old value of `msg.len`.#footnote[Formally, Armv8 specifies an *other-multi-copy atomic* memory model: a core can forward from its own store buffer early, whereas once a write becomes visible to any external core, all external cores observe it coherently @pulte-arm-2018.]"
```

### Rule 3: Break cookie-cutter 4-beat stamping

Keep the underlying pedagogical flow (hook -> mechanism -> trade-off -> engineering rule), while removing the repetitive surface template:

- **Vary leaf openings within every chapter:** Rotate across (a) a short code or struct puzzle (like `9.1` `add_column` or `9.3` `cache-line-size` vs. `cache-line-sizes`), (b) a tiny thought experiment (like two processes printing the same virtual address), (c) a production operational symptom (like two Kubernetes pods at 99% memory), and (d) a sharp measurement contrast. Never open two consecutive leaves with `"Doing X takes A, yet/whereas Y takes B"`.
- **Cap literal rhetorical question marks:** At most **one** leaf per chapter may ask a literal `"Why not...?"` or `"If X, why...?"` question. In other leaves, fold the skeptical objection naturally into prose (*"Keeping every row open looks tempting until you count the silicon area of one sense amplifier per word line."* / *"Enabling 2 MiB huge pages globally trades TLB reach against clearing latency, internal fragmentation, and compaction stalls."*). Treat any `skeptical_question` field in `state/syllabus_v2.json` as an objection to address, not a quiz line to copy, and never answer with a standalone `"Yes."` or `"No."` stunt.
- **Drop `"is therefore"` verdict glue and cloned chapter closers:** State practitioner rules directly without robotic `"X is therefore a bug"` transitions (at most two `(is|was|are|were) therefore` per chapter). Never end a chapter with `"...the subject of Section X.1."` or `"...the subject of @sec-..."`—write a natural conceptual bridge specific to the next chapter's problem.
- **Consequences and recommendations:** Put an operational consequence inside the paragraph that derives it. Never add a detached numbers-free recap paragraph. Place each approved recommendation from `state/opinions.yaml` beside its evidence, along with the condition under which it stops holding. Do not save every verdict for the final paragraph, scold the reader, or close on a slogan.
- **Cross-references and endings:** Place a forward link only inside the sentence that raises that question, at most four per leaf. Never write a closing paragraph whose job is to recite future sections (`"This accounting/advice/verdict rests on..."`). Stop at the last technical fact the leaf needs; only the last leaf of a chapter may lead into the next chapter.

### Rule 4: Monday-morning bridges for high-level language engineers

Most 0–8 YoE readers write Python, Go, Rust, Java, TypeScript, or C# alongside C/C++. Once or twice per chapter (2–4 crisp sentences, zero fluff), connect the hardware mechanic to a failure they actually debug at work (for example, pointer-chasing Python lists / Java `ArrayList<Order>` vs. flat NumPy/Arrow/Rust `Vec`/Go slices, Redis `BGSAVE` or Python `multiprocessing` `fork()` copy-on-write physical growth while individual RSS stays flat, Kubernetes `memory.current` alerts on harmless file cache, or single-token LLM decode vs. prompt prefill).

No approved opinion for this leaf means a plain technical conclusion. Never invent a stance, an incident, a team, a customer or a "we once saw".

## 3. Match this voice

Read all three before drafting. The first is what v1.0 did wrong, the second is banned, and the third is the target.

- *Too compressed (v1.0 flaw):* "An inclusive L3 must reserve room for every line in the private caches. Sixteen cores with 2 MiB of L2 each could fill a 32 MiB L3 with copies alone. A non-inclusive L3 lets a line reside in L2, L3, or both."
- *Banned AI chatter:* "Here's where cache design gets really interesting! You might assume L3 holds everything in L1 and L2, right? Not anymore. Duplicating 2 MiB across 16 cores eats your 32 MiB L3 for breakfast—a game-changer later on!"
- *Target voice:* "When dual- and quad-core processors had tiny L2 caches, making L3 strictly inclusive—forcing it to duplicate every line sitting in any core's L1 or L2—was an easy bargain. Checking L3 told the coherence logic right away whether any core on the die held a line. Scale that rule to modern core counts and the arithmetic turns ugly fast. Sixteen cores with 2 MiB of private L2 apiece would consume an entire 32 MiB L3 just duplicating data the cores already hold, reducing an expensive shared cache to a giant tag directory. Most modern server and desktop CPUs therefore abandon strict inclusion for a non-inclusive L3, saving shared SRAM for lines evicted from L2. That rescues capacity, and you pay for it during thread communication: because an L3 miss no longer proves a line is absent from the chip, a core reading shared data may have to pull a modified copy out of a neighbor's private L2 via a directory lookup. We will measure that handoff in Section 5—and it is the main reason contested locks hurt far more than an ordinary L3 hit suggests."

What makes the third one work: it says why the old design was sensible, lets arithmetic break it, names the new design, and states what the fix costs. The sentences run from 13 words to 47.

The anchor is quoted exactly from the Master Directive and is exempt from three rules below: it uses em dashes, it runs seven sentences in one paragraph, and its "Section 5" uses v1.0 numbering. New prose uses zero em dashes, defaults to 1 to 3 sentences per paragraph, and links with Typst labels. Copy its reasoning, not its ending: a leaf does not need a closing forward hook.

## 4. Rules for the prose

**Rhythm**
- Target a 75% DDIA/OSTEP + 25% Beej cadence: mean sentence length around 19–22 words, at most 22% long sentences (30+ words, target 12–20%, printed by `tools/slop_linter.py`), at least 65% short paragraphs (1–3 sentences, one idea per paragraph), and light natural contractions (`don't`, `doesn't`, `isn't`) plus direct `"you"` address outside formal definitions, contracts, or action warnings.
- In any paragraph of four or more sentences, sentence lengths must have a standard deviation of at least 4.5 words (`tools/slop_linter.py` measures it).
- Never insert a generic 3-to-6-word dramatic fragment ("The obstacle is distance.", "The slowdown is fickle.", "Two things defeat it.") or a rhetorical question to raise the score. Every short sentence must carry a real fact, invariant, or measurement ("Latency fell from 4.42 to 1.03 ns.").
- Fix a flat paragraph by joining a cause to its effect, or by breaking a 35–50 word compound chain into crisp 1–3 sentence paragraphs (repeating `@key` / `@fig-` when a split paragraph retains a speedup or percentage claim). Padding one sentence to pass the check makes the prose worse.
- Dry deadpan humor is welcome at most once per leaf when it passes both clauses of the deletion test in `references/beej-craft-notes.md`: keep it only if deleting it loses a technical fact or boundary that the next sentence does not repeat. Use none in a line that tells the reader what action to take.

**Signposting**
Address the reader directly when a step needs it, as in "Suppose we double the stride" or "Consider a 512-column matrix". No stock transition phrase is required.

**Banned**
- Synthetic chatter: "buckle up", "here's the kicker", "spoiler alert", "let's dive", "let's unpack", "let's delve", "it's not just X, it's Y", "in today's modern", "in today's fast-paced", "crucially", "game-changer", "at the end of the day"
- Exclamation marks in prose
- Zero em dashes (`—`) in prose, zero `!`, and zero bare `~` before numbers (use `about`, `roughly`, or `≈`)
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
python3 tools/slop_linter.py --with-detect --strict-ungrounded --strict-style book/chapters/<chapter>.typ
python3 tools/check_prose.py book/chapters/<chapter>.typ
python3 tools/check_figure.py --allow-tall-plot book/chapters/<chapter>.typ
~/.local/bin/typst compile --root . book/main.typ book/build/memory-2026.pdf
```

Read the leaf aloud straight after the one before it. Then check:

1. It does not open, place its recommendation, and end in the same shape as the previous leaf.
2. Every paragraph adds a fact that its neighbors and its figure do not.
3. The chapter so far has at most one explicit rhetorical question and no closing link dumps.
4. Each recommendation traces to an approved opinion ID, sits beside its evidence, and states when it stops holding.
5. Every figure, number, and scope qualifier (`to a shared page`, `in our model`, `a single`, `to clear`, `historically`) agrees with the prose, `HEAD`, and the ledger.
6. The word count is at or under budget, with nothing added to reach it.
7. Two independent reviewers (Opus and Astra) score the edited diff **10/10** on `references/beej-craft-notes.md` §6 (or verify every finding closed cleanly).

Report the leaf ID, word count, opinion IDs used, citations checked, linter result, and any `PENDING` data.

**Whole-chapter pass.** When the last leaf of a chapter is drafted, run a whole-chapter seam and anti-slop review across the entire assembled chapter in one context. Cut repeated templates, merge redundant paragraphs, verify cross-leaf rhythm, and update the ledger only after all gates pass on the whole chapter.
