// HTML web edition entrypoint for GitHub Pages (compiled via `tools/build_web.py`).
// Shares every chapter, CSV plot, diagram, code listing, footnote, and BibTeX citation
// directly with `book/main.typ`.

#set document(
  title: "What Every Programmer Needs to Know About Memory in 2026",
  author: "knmn2000",
)

#let appendix-mode = state("appendix-mode", false)

#set heading(numbering: "1.1")

#set figure(
  numbering: n => {
    let sec = counter(heading).get().first()
    if sec > 0 {
      let prefix = if appendix-mode.get() { numbering("A", sec) } else { str(sec) }
      prefix + "." + str(n)
    } else { str(n) }
  },
)

#show heading.where(level: 1): it => {
  counter(figure.where(kind: image)).update(0)
  counter(figure.where(kind: table)).update(0)
  counter(figure.where(kind: raw)).update(0)
  it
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

#bibliography("references.bib", title: [References], style: "ieee")
