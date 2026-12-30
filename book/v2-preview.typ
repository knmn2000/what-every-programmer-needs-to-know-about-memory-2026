#import "template.typ": monograph, appendix-mode

// Edition 2.0 cumulative build wrapper — includes every completed v2.0 chapter end-to-end
// while binding not-yet-migrated chapter labels to clean section metadata stubs until
// book/main.typ switches over at full 12-chapter completion.

#show ref: it => {
  if it.element != none and it.element.func() == metadata {
    it.element.value
  } else {
    it
  }
}

#show: monograph.with(
  title: "What Every Programmer Needs to Know About Memory in 2026",
  author: "Karan Mannan",
  date: "December 2026",
  version: "Version 2.0 (Phase 3 Progress — Chapters 1–9, 12 & Appendices A–B)",
  abstract: [
    Edition 2.0 empirical systems monograph covering modern memory hierarchies from DRAM physics and CPU caches through virtual memory, instruction frontends, multicore coherence, operating-system storage boundaries, GPUs, compiler aliasing, performance tooling, and hardware memory security. This cumulative preview stitches all completed v2.0 chapters end-to-end.
  ],
  license-box: [
    Copyright © 2026 Karan Mannan \
    Prose & figures: CC BY-SA 4.0 · Code: MIT
  ],
  source-manifests: (),
)

// Stubs for not-yet-rebuilt v2.0 chapters (removed chapter-by-chapter as Phase 3 completes).
#box(height: 0pt, width: 0pt)[
  #metadata([Section 10.1]) <sec-play-budgets>
  #metadata([Section 10.2]) <sec-play-layout>
  #metadata([Section 10.3]) <sec-play-allocation>
  #metadata([Section 10.4]) <sec-play-placement>
  #metadata([Section 10.5]) <sec-case-gemm>
  #metadata([Section 10.6]) <sec-case-spsc>
  #metadata([Section 10.7]) <sec-case-lookups>
  #metadata([Section 10.8]) <sec-case-gpu-pipeline>
  #metadata([Section 11.1]) <sec-is-it-memory>
  #metadata([Section 11.2]) <sec-which-line>
  #metadata([Section 11.3]) <sec-layout-heap-gpu>
]

#include "chapters/01-introduction.typ"
#include "chapters/02-main-memory.typ"
#include "chapters/03-cpu-caches.typ"
#include "chapters/04-virtual-memory.typ"
#include "chapters/05-instruction-caches-frontend.typ"
#include "chapters/06-multicore-coherence-ordering-numa.typ"
#include "chapters/07-os-and-storage-boundary.typ"
#include "chapters/08-gpu-and-accelerator-memory.typ"
#include "chapters/09-compiler-aliasing-language-layouts.typ"
#counter(heading).update(11)
#include "chapters/12-security-virtualization-emerging-tiers.typ"

#counter(heading).update(0)
#appendix-mode.update(true)
#set heading(numbering: "A.1")
#include "chapters/A-testbeds-and-method.typ"
#include "chapters/B-cross-vendor-tools.typ"

#bibliography("references.bib", title: [References], style: "ieee")
