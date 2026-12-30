#import "template.typ": monograph, appendix-mode

#show: monograph.with(
  title: "What Every Programmer Needs to Know About Memory in 2026",
  author: "Karan Mannan",
  date: "December 2026",
  version: "Version 2.1",
  abstract: [
    Reading 64 MiB from main memory takes 1.12 ms when streamed sequentially and 78.6 ms when chased through pointers, a 70-fold gap on the same bytes and the same DRAM. Processor core counts, vector widths, and GPU throughput have scaled far faster than memory latency, so hardware hides that gap with multi-level caches, banked DDR5 and HBM channels, out-of-order miss overlap, unified-memory packages, and wide warp schedulers, all of which reach full speed only when software cooperates. This monograph gives working engineers a quantitative physical model across DRAM, CPU caches, virtual memory, instruction frontends, multicore coherence, operating-system I/O, GPUs, compilers, profilers, and hardware memory security, pairing portable C11 benchmarks and live Apple M3 Pro measurements with verified primary manuals and peer-reviewed studies.
  ],
  license-box: [
    Copyright © 2026 Karan Mannan \
    Prose & figures: CC BY-SA 4.0 · Code: MIT
  ],
  source-manifests: (),
)

#{
  set par(leading: 0.42em, spacing: 0.18em)
  outline(title: [Contents], depth: 2, indent: 0.9em)
}

#include "chapters/01-introduction.typ"
#include "chapters/02-main-memory.typ"
#include "chapters/03-cpu-caches.typ"
#include "chapters/04-virtual-memory.typ"
#include "chapters/05-instruction-caches-frontend.typ"
#include "chapters/06-multicore-coherence-ordering-numa.typ"
#include "chapters/07-os-and-storage-boundary.typ"
#include "chapters/08-gpu-and-accelerator-memory.typ"
#include "chapters/09-compiler-aliasing-language-layouts.typ"
#include "chapters/10-what-programmers-can-do.typ"
#include "chapters/11-memory-performance-tools.typ"
#include "chapters/12-security-virtualization-emerging-tiers.typ"

#counter(heading).update(0)
#appendix-mode.update(true)
#set heading(numbering: "A.1")
#include "chapters/A-testbeds-and-method.typ"
#include "chapters/B-cross-vendor-tools.typ"

#pagebreak()
#bibliography("references.bib", title: [References], style: "ieee")

#include "index.typ"
