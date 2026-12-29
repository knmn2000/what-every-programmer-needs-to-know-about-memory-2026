#import "template.typ": monograph

#show: monograph.with(
  title: "What Every Programmer Needs to Know About Memory in 2026",
  author: "Karan Mannan",
  date: "December 2026",
  version: "Version 1.0",
  abstract: [
    As processor core counts, vector widths, and accelerator throughput grow faster than off-chip memory speed, memory access remains the primary performance bottleneck for most software. Hardware designers hide much of that delay with CPU caches, out-of-order memory controllers, unified-memory packages, and high-bandwidth GPU memory, yet none of those mechanisms reaches full speed without cooperation from software. Most programmers rarely see how physical RAM, caches, virtual memory, coherence traffic, and accelerator links interact beneath high-level code. This paper explains how memory subsystems are built and what they cost on mainstream 2026 hardware, and shows what programs can do in data layout, concurrency, and measurement to use that hardware well.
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
  ),
)

#include "chapters/01-introduction.typ"
#include "chapters/02-main-memory.typ"
#include "chapters/03-cpu-caches.typ"
#include "chapters/04-virtual-memory.typ"
#include "chapters/05-multicore-coherence-ordering-numa.typ"
