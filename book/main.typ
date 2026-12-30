#import "template.typ": monograph, appendix-mode

#show: monograph.with(
  title: "What Every Programmer Needs to Know About Memory in 2026",
  author: "Karan Mannan",
  date: "December 2026",
  version: "Version 2.0",
  abstract: [
    Processor core counts, vector widths, and accelerator throughput have grown far faster than the speed of fetching a word from main memory. Hardware hides much of that gap with multi-level CPU caches, banked DDR5 and HBM channels, out-of-order miss overlap, unified-memory packages, and wide GPU warp schedulers, yet those mechanisms reach full speed only when software cooperates. This monograph explains how modern memory hierarchies work from DRAM cells and cache sets through virtual memory, instruction frontends, multicore coherence, operating-system storage queues, GPUs, compiler aliasing, performance tooling, and hardware memory security, pairing portable C11 microbenchmarks and live Apple M3 Pro measurements with verified primary hardware manuals and peer-reviewed studies.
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
