#import "template.typ": monograph

#show: monograph.with(
  title: "What Every Programmer Needs to Know About Memory in 2026",
  author: "Karan Mannan",
  date: "December 2026",
  version: "Version 1.0",
  abstract: [
    Processor core counts, vector widths, and accelerator throughput have grown far faster than the speed of fetching a word from main memory. Hardware hides much of that gap with CPU caches, multiple memory channels, unified-memory packages, and high-bandwidth GPU memory, but those mechanisms reach full speed only when software cooperates. This paper explains how physical DRAM, CPU caches, virtual memory, multicore coherence, the Linux operating system, and GPU memory work on 2026 hardware, and shows how to use that model to write faster code and measure where a program waits.
  ],
  license-box: [
    Copyright © 2026 Karan Mannan \
    Prose & figures: CC BY-SA 4.0 · Code: MIT
  ],
  source-manifests: (
    yaml("sources/01-introduction.yaml"),
    yaml("sources/02-main-memory.yaml"),
    yaml("sources/03-cpu-caches.yaml"),
    yaml("sources/04-virtual-memory.yaml"),
    yaml("sources/05-multicore-coherence-ordering-numa.yaml"),
    yaml("sources/06-os-and-storage-boundary.yaml"),
    yaml("sources/07-gpu-and-accelerator-memory.yaml"),
    yaml("sources/08-what-programmers-can-do.yaml"),
    yaml("sources/09-memory-performance-tools.yaml"),
  ),
)

#include "chapters/01-introduction.typ"
#include "chapters/02-main-memory.typ"
#include "chapters/03-cpu-caches.typ"
#include "chapters/04-virtual-memory.typ"
#include "chapters/05-multicore-coherence-ordering-numa.typ"
#include "chapters/06-os-and-storage-boundary.typ"
#include "chapters/07-gpu-and-accelerator-memory.typ"
#include "chapters/08-what-programmers-can-do.typ"
#include "chapters/09-memory-performance-tools.typ"
