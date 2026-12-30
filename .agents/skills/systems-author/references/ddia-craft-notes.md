# Clean-room craft notes: *Designing Data-Intensive Applications*, 2nd edition

These notes record how the book teaches. They contain no text, analogies, examples or diagrams from it. Every illustration below comes from this monograph's own subject.

**Read this file instead of the book.** The source is All Rights Reserved. A drafting agent never opens the PDF, quotes it, or asks another agent for a passage from it. If a sentence you wrote feels borrowed, delete it and start again from the mechanism.

**What was read.** 45 PDF pages across three technical stretches: storage engines (136–152), write skew and serial execution (333–344), clocks and process pauses (392–407).

## Measured rhythm

Sentence statistics from extracted text, set against the 34,000-word v1.0 manuscript with code removed. Text extraction splits some paragraphs at page breaks, so treat the figures as approximate.

| Sample | Mean sentence | Spread (std-dev) | 10 words or fewer | 30 words or more | Median spread inside 4+ sentence paragraphs | Such paragraphs below 4.5 |
|---|---|---|---|---|---|---|
| Storage engines | 21.9 | 8.7 | 9% | 17% | 7.6 | 5% |
| Write skew, serial execution | 21.2 | 9.5 | 11% | 14% | 6.8 | 10% |
| Clocks, pauses | 23.4 | 10.4 | 8% | 26% | 8.0 | 10% |
| v1.0 Sections 3–7 | 13.3–15.5 | 4.7–5.9 | 21–28% | 0–1% | 3.4–3.8 | 56–71% |
| v1.0 Section 8 | 21.7 | 10.1 | 13% | 19% | 4.8 | 40% |

Three conclusions follow.

- v1.0's flaw was a shortage of long sentences, whereas v2.1 drifted the opposite way (~40% sentences of 30+ words in several chapters). Aim for the middle: 19–22 words mean sentence length, at most 22% sentences of 30+ words (target 12–20%), and 1–3 sentence paragraphs (see `beej-craft-notes.md`).
- Use the calibrated Chapters 2 and 4 (`2.2`, `4.2`, `4.5`) as the current in-house voice benchmark rather than v1.0 Section 8.
- Questions are rare: 0 to 1.9 per thousand words. Socratic checks work only when rationed: budget at most one explicit rhetorical question per chapter, and state other objections as direct prose claims.

## Craft moves

### 1. Build the smallest thing that works, then let it fail

Open with something the reader could write in a minute, show that it works, and load it until it breaks. The failure motivates the next design. The reader never meets a structure before feeling the need for it.

*Here:* open the cache chapter's conflict section with a column sum over a 512-column matrix. It is correct. Its second pass is as slow as its first, although the first nine rows it touches fill under 2% of L1. Set indexing then arrives as the explanation.

*Failure mode:* opening with a definition, a history, or an announcement of what the section will cover.

### 2. Name things after the reader needs the name

Describe the behaviour in ordinary words, then attach the term in the same sentence or the next. Use the term again soon so it sticks. When a term has a competing everyday or industry meaning, spend one sentence separating them.

*Here:* "The core sends a request that both fetches the line and invalidates every other copy. Manuals call it a read for ownership (RFO)." An acronym that will appear only once or twice stays spelled out.

*Failure mode:* two unexplained acronyms in one sentence.

### 3. List what the current design cannot do

Before moving on, state the remaining defects plainly. The next design then has a job: it answers some of them and creates others. This gives a long chapter its spine without roadmap paragraphs.

*Here:* 2 MiB pages fix TLB reach. They leave internal fragmentation, slow first touch and the hunt for contiguous frames. Multi-size THP answers the last two, and it buys reach only where the hardware coalesces entries.

### 4. Voice the objection when the reader forms it

Skeptical questions arrive just after a mechanism makes an alternative look obvious. The question is short and fair. The next sentence answers it, usually with a physical or economic cause, and concedes what the alternative does better.

*Here:* after the set-associative lookup, ask why the cache does not compare all 512 tags. Then answer with comparator count, wire length and energy per access.

*Failure mode:* a question nobody would ask, planted so the text can answer it. Another is a question answered three paragraphs later.

### 5. Walk one instance with real values

Each mechanism gets a single concrete instance, and the figure and the prose use the same values. The general rule comes after the trace. Readers can check every step.

*Here:* that is the job of `0x7F1234606A9C` and `0x123456A9C`. A figure that invents a fresh address wastes the reader's earlier work.

### 6. Follow dense mechanics with what they bought

After a procedure or derivation, the text stops and says in ordinary language what the reader now has. These passages carry no new terms and no figures. They are short, and they add a consequence that the derivation left implicit.

*Here:* after deriving 70 lines in flight from latency and bandwidth, say that a core reaches full memory speed only when the program hands it many addresses that do not depend on each other.

*Failure mode:* restating the previous paragraph in softer words. If the breather would survive in any other section, it says nothing.

### 7. Tell concurrency failures as a sequence of events

Race conditions are narrated in time: who read what, what each party believed, and which promise was broken at the end. The violated requirement is stated in terms a user would recognise. The name of the anomaly comes last.

*Here:* a consumer sees `ready == 1` and reads the old payload. Give the two cores' stores and loads in order, state the wrong value printed, then name the missing release/acquire pair.

### 8. Audit the assumptions in ordinary-looking code

Take a short loop that would pass review and ask what has to be true for it to be correct. Each hidden assumption falls in turn, starting with the obvious one. The most damaging comes last.

*Here:* a bandwidth benchmark that allocates, times one pass and divides. It assumes the pages exist, the clock is steady, the thread stays on one core type, and the compiler kept the loop.

### 9. Compare along dimensions, never by product

Trade-offs are organised by what the reader pays: read cost, write cost, space, predictability. Each dimension names a winner and the cause. Both sides keep their real advantages. A table is worth its space when the reader will choose a row; prose carries the reasons.

*Here:* buffered reads, `mmap` and direct I/O compared on copies, eviction control, error handling and queue depth.

### 10. Give the verdict its condition

Rules of thumb are short, name the workload they hold for, and tell the reader what to measure when the workload differs. Last-resort techniques are labelled as such.

*Here:* "Pad per-thread counters to 128 bytes. Leave read-mostly arrays packed."

### 11. Give every cross-reference a payload

A forward pointer says what will be explained and why it matters. A backward pointer restates the one fact needed, so the reader need not turn back. The same few ideas return in new settings, which makes separate chapters feel like one argument.

*Here:* Little's Law appears for miss slots, then for NVMe queue depth, then for GPU warps. Each return names the new quantities for throughput and latency.

### 12. Keep the tone level

The prose is warm because it anticipates trouble. Humor may come from a fact, a number, or an honest limit, and it never decorates (see `beej-craft-notes.md` for the deletion test and anti-cringe guardrails). Bad outcomes are described exactly and without alarm. Mild judgments ("ugly", "hard to diagnose") appear when they are earned and are never repeated for effect.

## Where this monograph departs from the reference

| Trait in the reference | Our rule |
|---|---|
| 1.7–3.0 em dashes per thousand words | Zero em dashes in prose (enforced by `tools/check_prose.py`) |
| An occasional exclamation mark | None in prose |
| Long bulleted lists of problems, each item a paragraph | Analytical prose. Lists only for steps, short parallel items, or a decision the reader makes |
| Frequent "it depends on the workload" endings | State the condition, then commit to a verdict from `state/opinions.yaml` |
| Conceptual, with few measurements | Measured on Host A with portable C11 benchmarks in `benchmarks/`, backed by primary studies |
| Product surveys | Mechanisms. A product name appears only when a claim is about that product |

## Self-check before handing over a draft

1. Does the opening give the reader a concrete reason to care (a failure, a surprising number, or an older design that broke)?
2. Could a reader state why each new term exists before seeing its name?
3. Are objections answered directly with physical or economic causes (using at most one explicit rhetorical question per chapter)?
4. Does every paragraph add a concrete fact or consequence rather than recapping the previous paragraph in softer words?
5. Do figure and prose share their values?
6. Does each verdict sit beside its evidence and state when it stops being true?
7. Does each cross-reference sit inside the sentence that raises its question, with no closing link dumps?
