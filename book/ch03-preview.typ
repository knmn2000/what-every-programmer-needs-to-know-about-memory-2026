#import "template.typ": monograph

// Gate 2 standalone Chapter 3 calibration preview (10.2pt body, 0.56em leading, BibTeX references).
// Non-Chapter-3 v2.0 leaf labels are bound to metadata stubs here so pure Typst `@label`
// cross-references inside book/chapters/03-cpu-caches.typ resolve cleanly without compiling
// frozen v1.0 chapters.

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
  version: "Version 2.0 (Gate 2 Preview — Chapter 3)",
  abstract: [
    Gate 2 calibration slice for Edition 2.0: Chapter 3 (CPU Caches), rebuilt with argument-driven systems prose, unified monochrome-plus-one-accent vector figures (`book/memfig.typ`), primary-source BibTeX citations (`book/references.bib`), and live microbenchmark data from Host A (Apple M3 Pro).
  ],
  license-box: [
    Copyright © 2026 Karan Mannan \
    Prose & figures: CC BY-SA 4.0 · Code: MIT
  ],
  source-manifests: (),
)

// Resolve cross-chapter v2.0 labels outside Chapter 3 cleanly in this standalone preview.
#box(height: 0pt, width: 0pt)[
  #metadata([Section 1.1]) <sec-memory-bottleneck>
  #metadata([Section 1.2]) <sec-three-quantities>
  #metadata([Section 1.3]) <sec-three-machines>
  #metadata([Section 2.1]) <sec-sram-dram>
  #metadata([Section 2.2]) <sec-banks-bank-groups>
  #metadata([Section 2.3]) <sec-refresh-ecc>
  #metadata([Section 4.1]) <sec-private-address-space>
  #metadata([Section 4.2]) <sec-page-walk>
  #metadata([Section 4.3]) <sec-tlb-reach>
  #metadata([Section 4.4]) <sec-parallel-translation>
  #metadata([Section 4.5]) <sec-shootdowns>
  #metadata([Section 5.1]) <sec-instruction-supply>
  #metadata([Section 5.2]) <sec-branch-targets>
  #metadata([Section 5.3]) <sec-itlb-text>
  #metadata([Section 5.4]) <sec-code-layout>
  #metadata([Section 6.1]) <sec-coherence-directory>
  #metadata([Section 6.2]) <sec-false-sharing>
  #metadata([Section 6.3]) <sec-store-buffers>
  #metadata([Section 6.4]) <sec-acquire-release>
  #metadata([Section 6.5]) <sec-numa-cxl>
  #metadata([Section 7.1]) <sec-folios-faults>
  #metadata([Section 7.2]) <sec-mmap-collapse>
  #metadata([Section 7.3]) <sec-io-uring>
  #metadata([Section 7.4]) <sec-reclaim-mglru>
  #metadata([Section 7.5]) <sec-cgroups-psi>
  #metadata([Section 8.1]) <sec-warps-occupancy>
  #metadata([Section 8.2]) <sec-sectors-scratchpad>
  #metadata([Section 8.3]) <sec-roofline>
  #metadata([Section 8.4]) <sec-host-links-uma>
  #metadata([Section 9.1]) <sec-provenance>
  #metadata([Section 9.2]) <sec-restrict-mut>
  #metadata([Section 9.3]) <sec-inline-storage>
  #metadata([Section 9.4]) <sec-gc-scan>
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
  #metadata([Section 12.1]) <sec-tagging-isolation>
  #metadata([Section 12.2]) <sec-confidential-memory>
  #metadata([Section 12.3]) <sec-pooled-stacked>
  #metadata([Appendix A.1]) <app-testbeds>
  #metadata([Appendix A.2]) <app-method>
  #metadata([Appendix B.1]) <app-pmu-map>
]

#counter(heading).update(2)

#include "chapters/03-cpu-caches.typ"

#bibliography("references.bib", title: [References], style: "ieee")
