# Clean-room craft notes: *Beej's Guide to C Programming* (blended 25% with DDIA/OSTEP 75%)

These notes distill structural pedagogy, pacing, warmth, and anti-cringe guardrails from a full clean-room study of Chapters 0–41 of *Beej's Guide to C Programming* (CC BY-NC-ND 3.0). They contain **zero verbatim sentences, jokes, analogies, or quotes** from the source, and **no copy-pasteable sentences** meant for reuse across chapters.

**Target blend:** roughly **75% Kleppmann (DDIA) / Arpaci-Dusseau (OSTEP) rigor + 25% Beej warmth, breathing room, and dry wit**. Let hardware surprises and arithmetic supply the wit; never force comedy.

## 1. Measured rhythm and calibration target

| Corpus (body prose, code stripped) | Mean sentence | ≤10 words | ≥30 words | Paragraphs of ≤3 sentences | "you" / 1,000 w |
|---|---:|---:|---:|---:|---:|
| Beej's Guide to C (Ch. 0–41) | 14.1–15.5 | 28–39% | 5% | 96% | 25.6 |
| DDIA 2e sample | 21.2–23.4 | 8–11% | 14–26% | — | — |
| Our v2.1 Ch. 2 / Ch. 4 (too heavy) | 27.6 / 26.9 | 2% / 5% | 42% / 39% | 71% / 54% | 2.0 / 0.0 |
| **Target (75% DDIA + 25% Beej)** | **19–22 words** | **12–20%** | **12–20% (cap ≤22%)** | **≥65%** | **4–12** |

Key diagnostic findings from v2.1:
- **Over-long sentences:** v2.1 overcorrected v1.0's choppiness, pushing several chapters to ~40% sentences of 30+ words.
- **Zero contractions & absent `"you"`:** v2.1 had zero contractions in body prose and zero uses of `"you"` in Chapter 4. Natural contractions (`don't`, `doesn't`, `isn't`, `can't`, `you'll`) at up to ~6–8 per 1,000 words — never inside formal definitions, API contracts, or safety/action warnings — plus direct `"you"` address add warmth immediately without losing authority.

## 2. Ten adopted craft mechanics

1. **Shrink the scary topic to one new thing.** Name the intimidating reputation in one sentence, subtract what the reader already knows, and isolate the single unfamiliar rule.
2. **End the paragraph when the idea ends.** Default to 1–3 sentence paragraphs (one job per paragraph). Let a paragraph pass 100 words only when tracing one concrete instance end to end.
3. **Collect a prediction, show the result, then explain.** Set up the sensible guess, show the surprising measurement or hardware outcome, and hold the mechanism until after the reader wants it — never spoil the punchline in the setup sentence.
4. **Give the reader one place to look.** On complex diagrams or expressions, decode the inputs first, then direct the eye to the single arrow or bit-field that decides the next step.
5. **Make the tempting shortcut fail under one controlled change.** Hold everything else constant, flip one variable (e.g., different bank group vs. same bank group), and let the changed timing prove the point.
6. **Say the reader's doubt out loud.** Voice the objection right where it forms using concrete numbers — without staging filler openers ("Those numbers might look inconsistent...") or burning our single chapter question mark.
7. **Act first, name second, and clarify real-world vocabulary.** Explain the behavior, attach the canonical name, and call out once when specs and practitioners use one word differently (never introduce a jargon abbreviation before its section defines it).
8. **Buy one analogy, bound it tightly, and drop it before specs.** Use at most one everyday picture per leaf (at most three mapped parts, no cute characters), and never substitute the metaphor's nouns inside hardware specifications.
9. **Let a successful operation expose the hidden hazard.** Show how an ordinary working cache or TLB hit creates the failure (e.g., a peer's TLB hit supplying a stale frame after a PTE edit; RSS staying flat across `fork()` while physical frames double).
10. **Mark the boundary between measurement, inference, and checkable test.** Separate what the CSV or benchmark directly measured from what we infer from it, and give a concrete command or counter the reader can check.

## 3. Voice calibration matrix (Adopt / Adapt / Ban)

| Decision | Trait | Editing instruction (never clone phrasing verbatim) | Failure mode (Cringe AI / loss of authority) |
|---|---|---|---|
| **ADOPT** | Short 1–3 sentence paragraphs & direct `"you"` | Put the reader, core, kernel, or controller in the subject slot; give the reader one concrete calculation or diagram step to trace. | 55-word nominalized walls with zero actor; telling the reader what will "ruin" them personally. |
| **ADOPT** | Direct the eye to one detail | Point straight at one arrow, bit range, or curve knee after decoding inputs. | "Take a deep breath and admire this glorious wall of hex." |
| **ADOPT** | Let arithmetic carry the punchline | Give count, denominator, and tolerance together; stop when the number lands without prefacing it with a narrator teaser. | "Spoiler alert: huge pages weren't the magic bullet!" or repeating the exact count in a teaser sentence right before it. |
| **ADOPT** | Plain, literal warning | State which error is corrected, who learns of it, and which path remains uncovered — zero theatrics. | "Silent corruption is a 3 a.m. nightmare that murders production." |
| **ADAPT** | Light contractions | Up to ~6–8 per 1,000 words (`don't`, `doesn't`, `isn't`) outside formal definitions, contracts, and action warnings. | Colloquial slang (`gonna`, `kinda`, `nope`, `yep`, `folks`). |
| **ADAPT** | Calling awkward designs awkward | State the concrete physical or economic cost that caused the awkward design, without mocking the designers. | "DRAM has a bizarre sense of humor about reads." |
| **BAN** | Cheerleading & exclamation marks | Never grade a fact with *wild*, *stranger*, *crazy*, *amazing*, or `!`. | "The second penalty is stranger!" / "Here's the wild part!" |
| **BAN** | Hardware with feelings | Duties and physical limits only — never *wants*, *loves*, *panics*, *gets tired*, or *punishes*. | "Your next read wants row B." / "Three costs punish that choice." |
| **BAN** | Pop-culture memes, fictional banter, winking asides | Zero film/game references, zero `(yes, really)`, `fun fact`, `pro tip`, `spoiler`, or straw-man reveals ("looks like a number somebody picked"). | "The TLB is the Gandalf of translation." / "Core 0 left the group chat." |
| **BAN** | Staged openers, trailer voice, pat-on-the-head | Never open with empty cadence frames ("The next rise has an ordinary cause."), 3-fragment trailers, or patronizing reassurance. | "One bank. One row. One chance." / "Don't worry, you've got this." |

## 4. Three fast tests for every edited paragraph

1. **The Two-Clause Deletion Test:** Delete any warm or witty phrasing. (a) If only the joke or narrator's reaction disappears, cut it. (b) Even if it states a fact, if the next sentence restates the same fact, cut the teaser and keep the precise sentence. Cap dry deadpan lines at **at most one per leaf**, and **zero** inside warnings that tell the reader what action to take.
2. **The Bug-Report / Senior-Engineer Test:** Read the sentence aloud to a mildly annoyed senior engineer, or ask whether it could sit unchanged in a technical bug report. If you would skip it or say it flatter, rewrite it flatter.
3. **The Qualifier Preservation Check (against `HEAD`):** Whenever you split or lighten a sentence, diff every scope qualifier against `HEAD` (`to a shared page`, `to clear`, `in our model`, `a single`, `historically`, `control register`, `completion`, `hardware walkers`, `kernel page pinning`, model/generation bounds). Number and citation inventories pass even when a dropped qualifier silently corrupts the claim.

## 5. Linter and mechanical gates

- **Required linter invocation:** `python3 tools/slop_linter.py --with-detect --strict-ungrounded --strict-style <files>` (plus `python3 tools/check_prose.py <files>`).
- **Split paragraphs safely:** Repeat `@key` or `@fig-` / `@tab-` inside any new paragraph that carries a speedup or percentage claim (`--strict-ungrounded`).
- **4+ sentence paragraphs:** Must hit sentence-length population std-dev ≥ 4.5 words; fix monotony by joining a cause to its effect, never by inserting a dramatic stub.
- **Zero em dashes (`—`), zero `!`, zero bare `~` before numbers** (Typst renders `~` as a non-breaking space; write `about`, `roughly`, or `≈`).
- **Command openers:** Vary paragraph openings; cap imperative command openers (`Follow...`, `Suppose...`, `Look at...`, `Picture...`) at **2 per leaf** so the chapter never feels scripted.
- **Question budget:** At most **one** rhetorical question per chapter (`Why ...?` / `If ..., why ...?`); express other reader doubts as plain statements.

## 6. Ten-point Anti-Cringe & Beej-Fidelity Review Rubric (Phase 3 Gate)

Two independent reviewers score each row `1` (every passage passes) or `0` (any counterexample, citing line and smallest repair). Sign-off requires **10/10** from both reviewers.

1. **Delete the aside:** Removing any warm or witty phrase would lose a real, non-duplicated inference, boundary, or check — never narrator reaction or a teaser restated next.
2. **Read it literally:** Physical actors and actions stay accurate; no feelings, moods, or metaphors replacing technical nouns inside specs.
3. **Check the reader's task:** Direct `"you"` address guides a real calculation or inspection step; never begs applause, presumes panic, threatens the reader personally, or pats them on the head.
4. **Check objections & questions:** Objections get immediate causal answers; at most one rhetorical question per chapter.
5. **Test every short sentence:** Every ≤10-word sentence delivers a new concrete fact, result, or invariant — never a staged transition or cadence stub.
6. **Recover every condition:** Splitting and warming never drop a precondition, memory-ordering rule, timing scope, or hardware-generation bound.
7. **Evidence 100% intact:** Every number, unit, host, model conditional, citation, footnote, figure label, and measurement-vs-inference boundary survives accurately against `HEAD`.
8. **Trace recommendations:** Opinions stay bounded to their evidence, workload, and exceptions; zero invented war stories or overbroad slogans.
9. **Read adjacent leaves aloud:** Openings, transitions, and closers vary naturally; no repeated staged surprises or itinerary summaries.
10. **House limits & rhythm:** Strict `slop_linter.py`, `check_prose.py`, `check_figure.py`, and full Typst compile exit 0; unrounded 30+ word sentence share (printed by `tools/slop_linter.py`) is **≤22%** (target 12–20%), short paragraphs (1–3 sentences) are **≥65%**, and zero forced comedy remains.
