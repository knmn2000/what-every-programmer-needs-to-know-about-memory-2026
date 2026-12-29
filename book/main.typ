#import "template.typ": monograph

#show: monograph.with(
  title: "What Every Programmer Needs to Know About Memory in 2026",
  subtitle: "From DRAM physics, CPU caches, and virtual memory to multicore NUMA, GPUs, and practical software design",
  author: "Karan Mannan",
  year: "2026",
  edition: "First Edition (2026)",
  source-manifests: (
    yaml("sources/01-introduction.yaml"),
    yaml("sources/02-main-memory.yaml"),
  ),
)

#include "chapters/01-introduction.typ"
#include "chapters/02-main-memory.typ"
