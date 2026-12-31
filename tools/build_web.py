#!/usr/bin/env python3
"""Build the GitHub Pages online monograph & study-progress tracker from `book/web.typ`.

Compiles `book/web.typ` with Typst's native HTML backend, externalizes every
vector diagram/plot SVG into `docs/figures/`, structures chapters and checkable
sections with reading-time estimates and progress meters, adds an interactive
overview roadmap + hands-on C11 benchmark checklist, and writes `docs/index.html`,
`docs/styles.css`, `docs/app.js`, and `docs/.nojekyll`.
"""

from __future__ import annotations

import argparse
import html
import math
import re
import shutil
import subprocess
import sys
from pathlib import Path


CHAPTER_META: dict[str, tuple[str, str, str]] = {
    "1": ("Introduction", "Latency vs. bandwidth, Little's Law, three 2026 machines", "—"),
    "2": ("Main Memory", "1T1C DRAM cells, banks, row buffers, DDR5 refresh & ECC", "—"),
    "3": ("CPU Caches", "Hierarchy, set conflicts, write-back, non-inclusive L3, MLP", "b1–b4"),
    "4": ("Virtual Memory", "Page walks, DTLB reach, 16 KiB/mTHP, VIPT, shootdowns", "b5"),
    "5": ("Instruction Caches", "L1i, decoded-op cache, BTB, ITLB, PLT, PGO/LTO/BOLT", "—"),
    "6": ("Coherence & NUMA", "MESI/MOESI, false sharing, store buffers, C11 atomics, CXL", "b6, b13"),
    "7": ("OS & Storage", "Folios, faults, mmap collapse, io_uring, MGLRU, cgroup PSI", "—"),
    "8": ("GPU Memory", "Warps, occupancy, 32 B sectors, scratchpad banks, rooflines", "—"),
    "9": ("Compilers & Layouts", "Provenance, restrict/&mut, vectorization, SBO, Go GC scan", "—"),
    "10": ("Playbook & Cases", "Tiling, SoA, arenas, placement, GEMM, SPSC, Swiss, GPU", "b16–b18"),
    "11": ("Performance Tools", "Top-Down TMA, perf mem/c2c, pahole, pprof, Nsight/ROCm", "—"),
    "12": ("Security & Tiers", "Arm MTE, MPK, SEV-SNP/TDX bounce I/O, 3D V-Cache, HBM4, CXL", "—"),
    "A": ("Testbeds & Method", "Host A topology, randomized runners, prefaulting, noise floor", "all"),
    "B": ("Cross-Vendor Tools", "Intel, AMD, Arm, Apple, NVIDIA & Metal event/tool maps", "—"),
}

BENCHMARK_LABS: list[dict[str, str]] = [
    {
        "id": "lab-b1",
        "code": "b1",
        "file": "b1_latency_staircase.c",
        "focus": "Pointer-chase latency staircase across L1d, L2, L3, and DRAM",
        "section_id": "sec-cache-hierarchy",
        "section_label": "§3.1",
    },
    {
        "id": "lab-b2",
        "code": "b2",
        "file": "b2_mlp_chains.c",
        "focus": "Independent pointer chains (1 to 32) saturating memory-level parallelism",
        "section_id": "sec-littles-law",
        "section_label": "§3.6",
    },
    {
        "id": "lab-b3",
        "code": "b3",
        "file": "b3_set_conflicts.c",
        "focus": "Power-of-two L1d set conflicts vs. 64 B and 256 B row padding",
        "section_id": "sec-vipt-strides",
        "section_label": "§3.3",
    },
    {
        "id": "lab-b4",
        "code": "b4",
        "file": "b4_copy_bandwidth.c",
        "focus": "Write-allocate ownership traffic vs. streaming/libc copy bandwidth",
        "section_id": "sec-write-ownership",
        "section_label": "§3.4",
    },
    {
        "id": "lab-b5",
        "code": "b5",
        "file": "b5_translation.c",
        "focus": "DTLB reach, native 16 KiB / huge-page spans, and first-touch fault cost",
        "section_id": "sec-tlb-reach",
        "section_label": "§4.3",
    },
    {
        "id": "lab-b6",
        "code": "b6",
        "file": "b6_line_pingpong.c",
        "focus": "Contended shared atomics, 128 B sharding, and false-sharing spacing sweep",
        "section_id": "sec-false-sharing",
        "section_label": "§6.2",
    },
    {
        "id": "lab-b13",
        "code": "b13",
        "file": "b13_store_buffer_litmus.c",
        "focus": "Live Store-Buffering (SB) and Message-Passing (MP) C11 ordering litmus tests",
        "section_id": "sec-store-buffers",
        "section_label": "§6.3",
    },
    {
        "id": "lab-b16",
        "code": "b16",
        "file": "b16_gemm_stages.c",
        "focus": "Case 1: 5-stage 2048×2048 dense GEMM from columns to packed SIMD microkernel",
        "section_id": "sec-case-gemm",
        "section_label": "§10.5",
    },
    {
        "id": "lab-b17",
        "code": "b17",
        "file": "b17_spsc_stages.c",
        "focus": "Case 2: Mutex ring to 128 B-padded, shadow-cursor, and 64-batched SPSC queue",
        "section_id": "sec-case-spsc",
        "section_label": "§10.6",
    },
    {
        "id": "lab-b18",
        "code": "b18",
        "file": "b18_lookup_stages.c",
        "focus": "Case 3: Red-black tree to 15-key B-tree, SIMD Swiss table, and batch prefetch",
        "section_id": "sec-case-lookups",
        "section_label": "§10.7",
    },
]


def slugify(text: str) -> str:
    plain = re.sub(r"<[^>]+>", "", text)
    plain = html.unescape(plain).lower()
    plain = re.sub(r"[^a-z0-9]+", "-", plain).strip("-")
    return plain or "section"


def word_count(fragment: str) -> int:
    # Exclude code blocks and math markup from prose reading-time counts.
    cleaned = re.sub(r"<pre\b.*?</pre>", " ", fragment, flags=re.S)
    cleaned = re.sub(r"<math\b.*?</math>", " ", cleaned, flags=re.S)
    cleaned = re.sub(r"<[^>]+>", " ", cleaned)
    cleaned = html.unescape(cleaned)
    return len(re.findall(r"[A-Za-z0-9_'-]+", cleaned))


def read_mins(words: int) -> int:
    return max(1, math.ceil(words / 220))


def find_typst() -> str:
    for cand in (
        shutil.which("typst"),
        str(Path.home() / ".local" / "bin" / "typst"),
    ):
        if cand and Path(cand).is_file():
            return cand
    raise FileNotFoundError("typst binary not found in PATH or ~/.local/bin/typst")


def compile_raw_html(repo_root: Path, src: Path, raw_out: Path) -> str:
    raw_out.parent.mkdir(parents=True, exist_ok=True)
    typst = find_typst()
    cmd = [
        typst,
        "compile",
        "--root",
        str(repo_root),
        "--features",
        "html",
        "--format",
        "html",
        str(src),
        str(raw_out),
    ]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        sys.stderr.write(res.stdout)
        sys.stderr.write(res.stderr)
        raise SystemExit(f"typst HTML compile failed (exit {res.returncode})")
    return raw_out.read_text(encoding="utf-8")


def extract_parts(raw_html: str) -> tuple[str, str]:
    styles = "\n".join(re.findall(r"<style[^>]*>(.*?)</style>", raw_html, re.S))
    m = re.search(r"<body[^>]*>(.*)</body>", raw_html, re.S)
    if not m:
        raise ValueError("Could not locate <body> in Typst HTML output")
    return styles, m.group(1)


def externalize_svgs(body: str, figures_dir: Path) -> tuple[str, int]:
    if figures_dir.exists():
        shutil.rmtree(figures_dir)
    figures_dir.mkdir(parents=True, exist_ok=True)

    count = 0

    def repl_figure(match: re.Match[str]) -> str:
        nonlocal count
        fig_html = match.group(0)
        if "<svg" not in fig_html:
            return fig_html

        id_m = re.search(r'<figure\b[^>]*\bid="([^"]+)"', fig_html)
        cap_m = re.search(r"<figcaption[^>]*>(.*?)</figcaption>", fig_html, re.S)
        alt_raw = re.sub(r"<[^>]+>", "", cap_m.group(1)) if cap_m else "Monograph figure"
        alt_text = html.escape(re.sub(r"\s+", " ", html.unescape(alt_raw)).strip(), quote=True)

        def repl_svg(sm: re.Match[str]) -> str:
            nonlocal count
            count += 1
            svg = sm.group(0)
            fig_id = id_m.group(1) if id_m else f"fig-{count:02d}"
            svg_name = f"{fig_id}.svg"

            vb_m = re.search(r'viewBox="([^"]+)"', svg)
            w_pt, h_pt = 240.0, 120.0
            if vb_m:
                parts = [float(x) for x in vb_m.group(1).split()]
                if len(parts) == 4:
                    vx, vy, vw, vh = parts
                    w_pt, h_pt = vw, vh
                    pad = 4.0
                    new_vb = f"{vx - pad:g} {vy - pad:g} {vw + 2 * pad:g} {vh + 2 * pad:g}"
                    svg = re.sub(r'viewBox="[^"]+"', f'viewBox="{new_vb}"', svg, count=1)

            svg = re.sub(r'\s+style="[^"]*"', "", svg, count=1)
            w_px = round((w_pt + 8.0) * 96.0 / 72.0)
            h_px = round((h_pt + 8.0) * 96.0 / 72.0)
            svg = re.sub(r'\s+width="[^"]*"', f' width="{w_px}"', svg, count=1)
            svg = re.sub(r'\s+height="[^"]*"', f' height="{h_px}"', svg, count=1)

            (figures_dir / svg_name).write_text(svg, encoding="utf-8")

            wide = "true" if w_pt >= 360.0 else "false"
            max_px = 760 if w_pt >= 360.0 else min(520, max(380, round(w_pt * 1.9)))
            return (
                f'<div class="fig-canvas" data-wide="{wide}">'
                f'<img class="mem-svg" src="figures/{svg_name}" '
                f'width="{w_px}" height="{h_px}" style="max-width: min(100%, {max_px}px);" '
                f'loading="lazy" decoding="async" alt="{alt_text}">'
                f"</div>"
            )

        return re.sub(r"<svg\b.*?</svg>", repl_svg, fig_html, flags=re.S)

    out = re.sub(r"<figure\b.*?</figure>", repl_figure, body, flags=re.S)
    return out, count


def decorate_tables_and_code(fragment: str) -> str:
    fragment = re.sub(
        r"(<table\b.*?</table>)",
        r'<div class="table-wrap" tabindex="0">\1</div>',
        fragment,
        flags=re.S,
    )

    def repl_code(m: re.Match[str]) -> str:
        inner = m.group(1)
        lang_m = re.search(r'data-lang="([^"]+)"', inner)
        lang = lang_m.group(1) if lang_m else "code"
        return (
            '<div class="snippet">'
            f'<div class="line"><span class="code-lang">{html.escape(lang)}</span>'
            '<button type="button" class="copy">Copy</button>'
            "</div>"
            f"{inner}"
            "</div>"
        )

    return re.sub(r'<div class="mem-code">(.*?)</div>', repl_code, fragment, flags=re.S)


def parse_and_structure(body: str) -> tuple[str, list[dict], list[dict], str, str]:
    """Split Typst HTML body into structured chapters, leaves, bibliography, and endnotes."""
    bib_html = ""
    endnotes_html = ""

    bib_m = re.search(r'<section role="doc-bibliography">.*?</section>', body, re.S)
    if bib_m:
        bib_html = bib_m.group(0)
        body = body[: bib_m.start()] + body[bib_m.end() :]

    end_m = re.search(r'<section role="doc-endnotes">.*?</section>', body, re.S)
    if end_m:
        endnotes_html = end_m.group(0)
        body = body[: end_m.start()] + body[end_m.end() :]

    body = decorate_tables_and_code(body)
    bib_html = re.sub(
        r"<h2>References</h2>",
        '<h2 id="references">References<a class="heading-anchor" href="#references" aria-label="Link to References">#</a></h2>',
        bib_html,
        count=1,
    )
    endnotes_html = endnotes_html.replace(
        '<section role="doc-endnotes">',
        '<section role="doc-endnotes" id="footnotes-section"><h2 id="footnotes">Footnotes<a class="heading-anchor" href="#footnotes" aria-label="Link to Footnotes">#</a></h2>',
        1,
    )
    bib_html = bib_html.replace(
        '<section role="doc-bibliography">',
        '<section role="doc-bibliography" id="references-section">',
        1,
    )

    h2_matches = list(re.finditer(r"<h2([^>]*)>(.*?)</h2>", body, re.S))
    chapters: list[dict] = []
    all_leaves: list[dict] = []
    seen_ids: set[str] = {"overview", "references", "references-section", "footnotes", "footnotes-section"}

    for idx, hm in enumerate(h2_matches):
        ch_start = hm.end()
        ch_end = h2_matches[idx + 1].start() if idx + 1 < len(h2_matches) else len(body)
        raw_title_html = hm.group(2).strip()
        plain_title = html.unescape(re.sub(r"<[^>]+>", "", raw_title_html)).strip()

        num_m = re.match(r"^(\d+|[A-Z])\s+(.*)$", plain_title)
        if num_m:
            ch_num = num_m.group(1)
            ch_name = num_m.group(2)
        else:
            ch_num = str(idx + 1)
            ch_name = plain_title

        is_appendix = ch_num.isalpha()
        ch_id = f"app-{ch_num.lower()}" if is_appendix else f"ch-{int(ch_num):02d}"
        seen_ids.add(ch_id)

        ch_slice = body[ch_start:ch_end]
        h3_matches = list(re.finditer(r"<h3([^>]*)>(.*?)</h3>", ch_slice, re.S))

        intro_html = ch_slice[: h3_matches[0].start()] if h3_matches else ch_slice
        ch_figs = len(re.findall(r"<figure\b", ch_slice))
        ch_words = word_count(ch_slice)
        ch_mins = read_mins(ch_words)

        leaves: list[dict] = []
        for lidx, lm in enumerate(h3_matches):
            l_start = lm.end()
            l_end = h3_matches[lidx + 1].start() if lidx + 1 < len(h3_matches) else len(ch_slice)
            l_attrs = lm.group(1)
            l_title_html = lm.group(2).strip()
            l_plain = html.unescape(re.sub(r"<[^>]+>", "", l_title_html)).strip()

            id_m = re.search(r'\bid="([^"]+)"', l_attrs)
            if id_m:
                lid = id_m.group(1)
            else:
                base = "sec-" + slugify(l_plain)
                lid = base
                k = 2
                while lid in seen_ids:
                    lid = f"{base}-{k}"
                    k += 1
            seen_ids.add(lid)

            l_num_m = re.match(r"^([A-Z0-9]+\.\d+)\s+(.*)$", l_plain)
            l_num = l_num_m.group(1) if l_num_m else f"{ch_num}.{lidx + 1}"
            l_body = ch_slice[l_start:l_end]
            l_words = word_count(l_body)
            l_mins = read_mins(l_words)

            leaf = {
                "id": lid,
                "chk_id": f"chk-{lid}",
                "num": l_num,
                "title_html": l_title_html,
                "plain": l_plain,
                "body": l_body,
                "words": l_words,
                "mins": l_mins,
                "ch_id": ch_id,
                "ch_num": ch_num,
            }
            leaves.append(leaf)
            all_leaves.append(leaf)

        short_name, focus_desc, bench_tag = CHAPTER_META.get(
            ch_num, (ch_name, "", "—")
        )
        chapters.append(
            {
                "id": ch_id,
                "body_id": f"body-{ch_id}",
                "num": ch_num,
                "num_pad": ch_num if is_appendix else f"{int(ch_num):02d}",
                "eyebrow": f"Appendix {ch_num}" if is_appendix else f"Chapter {ch_num}",
                "title_html": raw_title_html,
                "name": ch_name,
                "short": short_name,
                "focus": focus_desc,
                "bench": bench_tag,
                "words": ch_words,
                "mins": ch_mins,
                "figs": ch_figs,
                "intro_html": intro_html,
                "leaves": leaves,
            }
        )

    # Render chapters and leaves with next-section links.
    next_by_id: dict[str, dict | None] = {}
    for i, leaf in enumerate(all_leaves):
        next_by_id[leaf["id"]] = all_leaves[i + 1] if i + 1 < len(all_leaves) else None

    rendered_chapters: list[str] = []
    for ch in chapters:
        leaf_blocks: list[str] = []
        for leaf in ch["leaves"]:
            nxt = next_by_id[leaf["id"]]
            if nxt:
                nxt_html = (
                    f'<a class="next-leaf" href="#{html.escape(nxt["id"], quote=True)}">'
                    f'Next: {html.escape(nxt["plain"])} →</a>'
                )
            else:
                nxt_html = '<a class="next-leaf" href="#references">Jump to References →</a>'

            chk_id = html.escape(leaf["chk_id"], quote=True)
            lid = html.escape(leaf["id"], quote=True)
            leaf_blocks.append(
                f'<article class="leaf unit" id="{lid}" data-leaf="{lid}" data-mins="{leaf["mins"]}" data-title="{html.escape(leaf["plain"], quote=True)}">'
                f'  <div class="leaf-head">'
                f'    <input type="checkbox" class="leaf-check" id="{chk_id}" data-leaf="{lid}" aria-labelledby="label-{chk_id}">'
                f'    <h3 id="label-{chk_id}">{leaf["title_html"]}'
                f'      <a class="heading-anchor" href="#{lid}" aria-label="Link to {html.escape(leaf["plain"], quote=True)}">#</a>'
                f'    </h3>'
                f'    <span class="leaf-meta"><span class="read-pill" aria-hidden="true">Read</span><span class="mins">~{leaf["mins"]} min</span></span>'
                f'  </div>'
                f'  <div class="leaf-content">{leaf["body"]}</div>'
                f'  <div class="leaf-foot">'
                f'    <label class="foot-check"><input type="checkbox" class="leaf-mirror" data-mirror="{chk_id}"><span>Mark §{html.escape(leaf["num"])} read</span></label>'
                f'    {nxt_html}'
                f'  </div>'
                f'</article>'
            )

        ch_id = html.escape(ch["id"], quote=True)
        body_id = html.escape(ch["body_id"], quote=True)
        bench_badge = f' · {html.escape(ch["bench"])}' if ch["bench"] != "—" else ""
        rendered_chapters.append(
            f'<section class="chapter group" id="{ch_id}" data-chapter="{ch_id}">'
            f'  <div class="line ch-top">'
            f'    <span class="eyebrow">{html.escape(ch["eyebrow"])}</span>'
            f'    <span class="badge">~{ch["mins"]} min · {ch["figs"]} figs{bench_badge}</span>'
            f'    <button type="button" class="bulk" data-chapter="{ch_id}">Check all</button>'
            f'    <button type="button" class="collapse-btn" aria-label="Toggle {html.escape(ch["eyebrow"], quote=True)}" aria-controls="{body_id}" aria-expanded="true"></button>'
            f'  </div>'
            f'  <h2>{ch["title_html"]}<a class="heading-anchor" href="#{ch_id}" aria-label="Link to {html.escape(ch["eyebrow"], quote=True)}">#</a></h2>'
            f'  <div class="meter"><progress max="{len(ch["leaves"])}" value="0" aria-label="{html.escape(ch["eyebrow"], quote=True)} progress"></progress><span>0 / {len(ch["leaves"])} read</span></div>'
            f'  <div class="body chapter-body" id="{body_id}">'
            f'    <div class="chapter-intro">{ch["intro_html"]}</div>'
            f'    {"".join(leaf_blocks)}'
            f'  </div>'
            f'</section>'
        )

    return "\n".join(rendered_chapters), chapters, all_leaves, bib_html, endnotes_html


def render_sidebar_nav(chapters: list[dict]) -> str:
    links = [
        '<a href="#overview" data-nav="overview"><span class="nav-ico" data-icon="grid"></span>Overview</a>'
    ]
    for ch in chapters:
        links.append(
            f'<a href="#{ch["id"]}" data-nav="{ch["id"]}" aria-label="{html.escape(ch["eyebrow"], quote=True)}, {html.escape(ch["short"], quote=True)}">'
            f'<span class="num">{html.escape(ch["num_pad"])}</span>'
            f'<span class="nav-label">{html.escape(ch["short"])}</span>'
            f'<small data-ch-badge="{ch["id"]}">0/{len(ch["leaves"])}</small>'
            f"</a>"
        )
    links.append(
        '<a href="#references-section" data-nav="references-section"><span class="nav-ico" data-icon="library"></span>References</a>'
    )
    links.append(
        '<a href="#footnotes-section" data-nav="footnotes-section"><span class="nav-ico" data-icon="book"></span>Footnotes</a>'
    )
    return "\n      ".join(links)


def render_overview_cards(chapters: list[dict], repo_url: str) -> str:
    # Card 1: Reading roadmap & chapter tracker
    map_rows: list[str] = []
    for ch in chapters:
        map_rows.append(
            f'<tr data-jump="{ch["id"]}">'
            f'  <td class="mono">{html.escape(ch["num_pad"])}</td>'
            f'  <td><a href="#{ch["id"]}"><strong>{html.escape(ch["name"])}</strong></a><div class="row-sub">{html.escape(ch["focus"])}</div></td>'
            f'  <td class="mono">{html.escape(ch["bench"])}</td>'
            f'  <td class="mono">~{ch["mins"]}m</td>'
            f'  <td class="mono" data-map-progress="{ch["id"]}">0/{len(ch["leaves"])}</td>'
            f"</tr>"
        )

    # Card 2: Hands-on C11 microbenchmarks checklist
    lab_rows: list[str] = []
    for lab in BENCHMARK_LABS:
        src_url = f"{repo_url}/blob/main/benchmarks/{lab['file']}"
        lid = html.escape(lab["id"], quote=True)
        lab_rows.append(
            f'<tr class="lab-row">'
            f'  <td><input type="checkbox" class="lab-check" id="{lid}" aria-labelledby="label-{lid}"></td>'
            f'  <td class="mono" id="label-{lid}"><a href="{html.escape(src_url, quote=True)}" target="_blank" rel="noopener noreferrer">{html.escape(lab["code"])}</a></td>'
            f'  <td><label for="{lid}">{html.escape(lab["focus"])}</label></td>'
            f'  <td class="mono"><a href="#{html.escape(lab["section_id"], quote=True)}">{html.escape(lab["section_label"])}</a></td>'
            f"</tr>"
        )

    return f"""
      <div id="cards">
        <article class="card group">
          <h2>
            <button type="button" aria-controls="card-roadmap" aria-expanded="true">
              <span class="card-ico" data-icon="table"></span>
              <span>Reading map &amp; chapter progress</span>
              <span class="card-pill" id="roadmap-pill">0 / {sum(len(c["leaves"]) for c in chapters)} read</span>
              <span class="down-ico" data-icon="down"></span>
            </button>
          </h2>
          <div class="body" id="card-roadmap">
            <p class="card-note">Click any row to jump straight to that chapter. Check off sections as you read: progress saves locally and can be exported or imported as JSON in the sidebar.</p>
            <div class="table-wrap" tabindex="0">
              <table class="roadmap-table">
                <thead>
                  <tr>
                    <th scope="col">#</th>
                    <th scope="col">Chapter &amp; focus</th>
                    <th scope="col">Bench</th>
                    <th scope="col">Time</th>
                    <th scope="col">Done</th>
                  </tr>
                </thead>
                <tbody>
                  {"".join(map_rows)}
                </tbody>
              </table>
            </div>
          </div>
        </article>

        <article class="card group">
          <h2>
            <button type="button" aria-controls="card-labs" aria-expanded="false">
              <span class="card-ico" data-icon="tools"></span>
              <span>Hands-on C11 microbenchmarks (b1–b18)</span>
              <span class="card-pill" id="labs-pill">0 / {len(BENCHMARK_LABS)} run</span>
              <span class="down-ico" data-icon="down"></span>
            </button>
          </h2>
          <div class="body" id="card-labs" hidden>
            <p class="card-note">Reproduce the empirical numbers from Chapters 3, 4, 6, and 10 on your own Linux or macOS CPU. Check off each benchmark once you run it and inspect its summary CSV.</p>
            <div class="snippet">
              <div class="line"><span class="code-lang">sh</span><button type="button" class="copy">Copy</button></div>
              <pre><code>git clone {html.escape(repo_url)}.git
cd what-every-programmer-needs-to-know-about-memory-2026/benchmarks
make strict
./run_host_a.sh   # Apple Silicon macOS (or ./run_host_b.sh on Linux)</code></pre>
            </div>
            <div class="table-wrap" tabindex="0">
              <table class="labs-table">
                <thead>
                  <tr>
                    <th aria-label="Done"></th>
                    <th scope="col">Binary</th>
                    <th scope="col">What it measures</th>
                    <th scope="col">Section</th>
                  </tr>
                </thead>
                <tbody>
                  {"".join(lab_rows)}
                </tbody>
              </table>
            </div>
          </div>
        </article>
      </div>
"""


STYLES_CSS = """/* Memory in 2026 — Online Monograph & Reading Tracker
 * Warm paper + calm systems-engineering chrome, harmonized light/dark themes.
 */

:root {
  --paper: #fcfbf8;
  --side: #f3f3ef;
  --panel: #fffefa;
  --ink: #1b2331;
  --text: #2a313c;
  --muted: #586372;
  --rule: #dbdedf;
  --rule-strong: #c5c9ce;
  --blue: #2455af;
  --tint: #e5edfc;
  --green: #15704a;
  --green-tint: #e3f5ec;
  --accent: #9b2c2c;
  --warm: #fff7e9;
  --fig-surface: #ffffff;
  --serif: "Newsreader", "Iowan Old Style", "Palatino Linotype", Georgia, serif;
  --sans: "Inter", system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
  --mono: "JetBrains Mono", ui-monospace, "SFMono-Regular", Consolas, monospace;
  --rail: 292px;
  color-scheme: light;
}

[data-theme="dark"] {
  --paper: #19212c;
  --side: #141b25;
  --panel: #202a37;
  --ink: #f2f4fa;
  --text: #d3dae5;
  --muted: #a6b4c8;
  --rule: #354252;
  --rule-strong: #46566b;
  --blue: #97baff;
  --tint: #263c5d;
  --green: #73dcaa;
  --green-tint: #1b3a30;
  --accent: #f08080;
  --warm: #302a24;
  --fig-surface: #fcfbf8;
  color-scheme: dark;
}

* { box-sizing: border-box; }
[hidden] { display: none !important; }

html {
  scroll-behavior: smooth;
  scroll-padding-top: 24px;
  background: var(--paper);
  color: var(--text);
}

body {
  margin: 0;
  background: var(--paper);
  color: var(--text);
  font: 16px/1.66 var(--sans);
  -webkit-font-smoothing: antialiased;
  text-rendering: optimizeLegibility;
}

a { color: var(--blue); text-underline-offset: 3px; }
a:hover { color: var(--accent); }
button, input { font: inherit; color: inherit; }
button {
  background: none;
  border: 0;
  cursor: pointer;
  padding: 0;
  display: inline-flex;
  align-items: center;
  gap: 8px;
}
button:hover { color: var(--blue); }
:focus-visible { outline: 2px solid var(--blue); outline-offset: 2px; }

.icon {
  width: 17px;
  height: 17px;
  stroke: currentColor;
  stroke-width: 1.8;
  fill: none;
  stroke-linecap: round;
  stroke-linejoin: round;
  flex: none;
}

.mono { font-family: var(--mono); font-size: 13px; }
.line, .brand, .meter, nav a, div.search, .files { display: flex; align-items: center; gap: 10px; }
.line { justify-content: space-between; }

/* Subtle top reading progress hairline */
#read-progress {
  position: fixed;
  top: 0;
  left: 0;
  height: 2.5px;
  width: 0%;
  background: var(--blue);
  z-index: 200;
  transition: width 80ms linear;
}

/* Mobile top bar */
.mobile-header {
  display: none;
  align-items: center;
  gap: 12px;
  background: var(--paper);
  border-bottom: 1px solid var(--rule);
  position: sticky;
  top: 0;
  padding: 11px 16px;
  z-index: 120;
  font-weight: 700;
  font-size: 15px;
  color: var(--ink);
}
.mobile-header .mobile-pct {
  margin-left: auto;
  font: 600 13px var(--mono);
  color: var(--blue);
}
#close { display: none; }

#shade {
  position: fixed;
  inset: 0;
  background: rgba(9, 20, 39, 0.45);
  z-index: 130;
}

/* Sidebar */
aside {
  width: var(--rail);
  height: 100dvh;
  position: fixed;
  inset: 0 auto 0 0;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  background: var(--side);
  border-right: 1px solid var(--rule);
  padding: 22px 18px 16px;
  font-size: 14px;
  z-index: 140;
}

.brand {
  font-weight: 700;
  font-size: 15.5px;
  letter-spacing: -0.4px;
  color: var(--ink);
  margin-bottom: 22px;
}
.brand a {
  display: inline-flex;
  align-items: center;
  gap: 10px;
  color: inherit;
  text-decoration: none;
}
#logo {
  background: var(--blue);
  color: #ffffff;
  display: grid;
  place-items: center;
  width: 30px;
  height: 30px;
  border-radius: 7px;
  flex: none;
}
[data-theme="dark"] #logo { color: #141b25; }
#logo svg { width: 19px; height: 19px; stroke-width: 2.1; }

aside .line { font-size: 13px; }
#percent, .num, small, #total, .meter, .eyebrow, .badge, .source-link, .card-pill {
  font-family: var(--mono);
  font-size: 12.5px;
}
#percent { color: var(--blue); font-weight: 600; }

progress {
  display: block;
  appearance: none;
  border: none;
  background: var(--rule);
  border-radius: 10px;
  height: 6px;
  width: 100%;
  overflow: hidden;
  flex: none;
}
progress::-webkit-progress-bar { background: var(--rule); }
progress::-webkit-progress-value { background: var(--blue); }
progress::-moz-progress-bar { background: var(--blue); }
#overall { margin: 8px 0 6px; }
#total, .num, small, .meter, .source-link, footer, div.search { color: var(--muted); }
#total { font-size: 12px; }

.filters {
  display: flex;
  padding: 3px;
  border: 1px solid var(--rule);
  background: color-mix(in srgb, var(--rule) 40%, transparent);
  margin: 16px 0 10px;
  border-radius: 8px;
}
.filters button {
  flex: 1;
  justify-content: center;
  padding: 4px 6px;
  font-size: 12.5px;
  font-weight: 600;
  border-radius: 5px;
}
.filters [aria-pressed="true"] {
  background: var(--panel);
  box-shadow: 0 1px 3px rgba(0, 0, 0, 0.12);
  color: var(--blue);
}

div.search {
  background: var(--panel);
  border: 1px solid var(--rule);
  border-radius: 8px;
  padding: 6px 9px;
  gap: 7px;
}
div.search:focus-within { border-color: var(--blue); }
div.search input {
  border: none;
  outline: none;
  background: none;
  padding: 0;
  min-width: 0;
  flex: 1;
  font-size: 13.5px;
  color: var(--ink);
}
div.search input::placeholder { color: var(--muted); }
#lens { display: flex; }
#summary, #feedback { font-size: 12.5px; color: var(--blue); min-height: 0; }
#summary:not(:empty) { margin-top: 8px; }
#feedback:not(:empty) { margin-top: 6px; }

nav {
  padding: 14px 0;
  display: flex;
  flex-direction: column;
  gap: 2px;
}
nav a {
  padding: 6px 8px;
  border-radius: 6px;
  text-decoration: none;
  color: var(--text);
  font-weight: 500;
  font-size: 13.5px;
  gap: 8px;
}
nav a:hover, nav [aria-current="location"] {
  background: var(--tint);
  color: var(--blue);
}
nav [aria-current="location"] { font-weight: 650; }
nav [aria-current="location"] .num { color: inherit; }
.nav-label {
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.num { width: 20px; text-align: center; flex: none; }
.nav-ico { display: inline-flex; width: 20px; justify-content: center; flex: none; }
.nav-ico svg { width: 15px; height: 15px; }
nav small {
  margin-left: auto;
  font-size: 11.5px;
  display: inline-flex;
  align-items: center;
  gap: 2px;
  flex: none;
}
nav small.done { color: var(--green); font-weight: 600; }
nav small svg.icon { width: 13px; height: 13px; color: var(--green); }

aside footer {
  border-top: 1px solid var(--rule);
  margin-top: auto;
  padding: 10px 2px 0;
  font-size: 13px;
}
aside footer button, aside footer a {
  padding: 6px 0;
  gap: 6px;
  text-decoration: none;
  color: var(--muted);
  display: inline-flex;
  align-items: center;
}
aside footer button:hover, aside footer a:hover { color: var(--blue); }
aside footer [data-icon] { display: inline-flex; align-items: center; }
aside footer svg.icon { width: 15px; height: 15px; }
.files { justify-content: space-between; }
#confirm { padding: 6px 0; color: var(--ink); font-size: 12.5px; }
#confirm button { font-weight: 650; margin-left: 6px; padding: 2px 6px; }
#yes { color: var(--accent); }

/* Main column */
main {
  margin-left: var(--rail);
  padding: 44px 5vw 110px;
  overflow-wrap: anywhere;
}
main > * {
  max-width: 800px;
  margin-inline: auto;
}

/* Hero & overview */
.eyebrow {
  display: inline-flex;
  align-items: center;
  gap: 9px;
  text-transform: uppercase;
  letter-spacing: 1.3px;
  font-weight: 650;
  color: var(--blue);
}
#edition::before {
  content: "";
  width: 22px;
  height: 2px;
  background: currentColor;
}
.hero-links-top { display: flex; gap: 14px; align-items: center; flex-wrap: wrap; }
.source-link {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  text-decoration: none;
}
.source-link:hover { text-decoration: underline; }
.source-link svg { width: 14px; height: 14px; }

.cover {
  display: flex;
  align-items: center;
  gap: 20px;
  margin: 16px 0 18px;
}
#hierarchy-art {
  width: 230px;
  flex: none;
  color: var(--blue);
}

h1, h2, h3, strong { color: var(--ink); }
.hero h1 {
  margin: 0;
  font-family: var(--serif);
  font-size: clamp(32px, 3.3vw, 44px);
  line-height: 1.1;
  letter-spacing: -0.025em;
  font-weight: 700;
  text-wrap: balance;
}
.hero-intro {
  font-family: var(--serif);
  font-size: 18px;
  line-height: 1.62;
  margin: 0 0 18px;
  color: var(--text);
}
.hero-cta {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
  align-items: center;
  margin-bottom: 12px;
}
.btn-primary {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 9px 15px;
  border-radius: 7px;
  background: var(--blue);
  color: #ffffff;
  font-size: 14px;
  font-weight: 600;
  text-decoration: none;
}
[data-theme="dark"] .btn-primary { color: #141b25; }
.btn-primary:hover { filter: brightness(1.08); color: #ffffff; }
[data-theme="dark"] .btn-primary:hover { color: #141b25; }

.btn-secondary {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 8px 14px;
  border-radius: 7px;
  border: 1px solid var(--rule-strong);
  background: var(--panel);
  color: var(--ink);
  font-size: 14px;
  font-weight: 550;
  text-decoration: none;
}
.btn-secondary:hover { background: var(--tint); border-color: var(--blue); color: var(--blue); }

.hero-license {
  font-size: 12.5px;
  color: var(--muted);
  margin: 0;
}

/* Collapsible Overview Cards */
#cards {
  margin-top: 26px;
  display: grid;
  gap: 10px;
}
.card, .table-wrap, .snippet {
  border: 1px solid var(--rule);
  border-radius: 10px;
  background: var(--panel);
}
.card { min-width: 0; }
.card h2 { margin: 0; font-size: 16px; }
.card button[aria-controls] {
  width: 100%;
  padding: 15px 18px;
  text-align: left;
  font-size: 15.5px;
  font-weight: 600;
  color: var(--ink);
  gap: 12px;
}
.card-ico { display: inline-flex; color: var(--blue); }
.card-ico svg { width: 19px; height: 19px; }
.card-pill {
  margin-left: auto;
  padding: 2px 8px;
  border-radius: 5px;
  background: var(--tint);
  color: var(--blue);
  font-weight: 600;
}
.card-pill.done {
  background: var(--green-tint);
  color: var(--green);
}
.down-ico { display: inline-flex; color: var(--muted); transition: transform 150ms ease; }
[aria-expanded="true"] .down-ico,
[aria-expanded="true"] .icon.down { transform: rotate(180deg); }
.card .body { padding: 4px 18px 18px; min-width: 0; }
.card-note { font-size: 14px; color: var(--muted); margin: 0 0 12px; }

.roadmap-table .row-sub {
  font-size: 12.5px;
  color: var(--muted);
  margin-top: 2px;
}
.roadmap-table tbody tr[data-jump] { cursor: pointer; }
.roadmap-table tbody tr[data-jump]:hover { background: var(--tint); }
.roadmap-table td[data-map-progress].done { color: var(--green); font-weight: 600; }

.labs-table td:first-child { width: 38px; padding-right: 0; }
.labs-table tr:has(:checked) td:not(:first-child) {
  text-decoration: line-through;
  color: var(--muted);
}

/* Chapter sections */
.chapter, #references-section, #footnotes-section {
  border-top: 1px solid var(--rule);
  margin-top: 44px;
  padding-top: 34px;
}
.ch-top { flex-wrap: wrap; gap: 8px; }
.badge {
  background: var(--tint);
  color: var(--blue);
  padding: 3px 8px;
  border-radius: 5px;
  font-weight: 600;
}
.bulk, .copy {
  margin-left: auto;
  font-size: 13px;
  font-weight: 600;
  color: var(--blue);
}
.collapse-btn { padding: 4px; color: var(--muted); }
.chapter > h2 {
  font-family: var(--serif);
  font-size: 30px;
  line-height: 1.2;
  letter-spacing: -0.02em;
  margin: 12px 0 4px;
  color: var(--ink);
}
.meter {
  margin: 14px 0 24px;
  white-space: nowrap;
  gap: 14px;
}
.meter progress { flex: 1; min-width: 0; }

/* Leaf sections (monograph reading typography) */
.chapter-intro, .leaf-content {
  font-family: var(--serif);
  font-size: 18px;
  line-height: 1.68;
  color: var(--text);
}
.chapter-intro p, .leaf-content p {
  margin: 0 0 1.05em;
  hyphens: auto;
}
.chapter-intro ul, .chapter-intro ol,
.leaf-content ul, .leaf-content ol {
  margin: 0.45em 0 1.15em;
  padding-left: 1.45em;
}
.chapter-intro li, .leaf-content li { margin-bottom: 0.42em; }

.leaf {
  border-top: 1px solid var(--rule);
  padding-top: 26px;
  margin-top: 28px;
  scroll-margin-top: 24px;
}
.chapter-body > .leaf:first-of-type {
  border-top: none;
  padding-top: 4px;
  margin-top: 8px;
}

.leaf-head {
  display: flex;
  align-items: flex-start;
  gap: 12px;
  margin-bottom: 14px;
}
.leaf-head h3 {
  margin: 0;
  font-family: var(--serif);
  font-size: 22px;
  line-height: 1.3;
  font-weight: 700;
  color: var(--blue);
  flex: 1;
}
.leaf-meta {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex: none;
  margin-top: 4px;
  font: 12px var(--mono);
  color: var(--muted);
}
.read-pill {
  display: none;
  padding: 2px 7px;
  border-radius: 4px;
  background: var(--green-tint);
  color: var(--green);
  font-weight: 600;
}
.leaf.is-done .read-pill { display: inline-block; }

.heading-anchor {
  margin-left: 6px;
  font: 400 0.78em var(--sans);
  color: var(--muted);
  text-decoration: none;
  opacity: 0;
  transition: opacity 120ms ease;
}
h2:hover .heading-anchor,
h3:hover .heading-anchor,
.heading-anchor:focus { opacity: 1; }

.leaf-foot {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin-top: 20px;
  padding: 10px 14px;
  border: 1px solid var(--rule);
  border-radius: 8px;
  background: var(--side);
  font-family: var(--sans);
  font-size: 13.5px;
}
.foot-check {
  display: inline-flex;
  align-items: center;
  gap: 9px;
  cursor: pointer;
  font-weight: 550;
  color: var(--ink);
}
.leaf.is-done .leaf-foot {
  border-color: color-mix(in srgb, var(--green) 45%, var(--rule));
}
.next-leaf {
  font-size: 13px;
  font-weight: 550;
  text-decoration: none;
}
.next-leaf:hover { text-decoration: underline; }

/* Custom checkboxes matching roadmap */
input[type="checkbox"] {
  appearance: none;
  width: 19px;
  height: 19px;
  border-radius: 5px;
  border: 1.5px solid var(--muted);
  background: var(--panel);
  cursor: pointer;
  margin: 0;
  display: grid;
  place-items: center;
  flex: none;
}
.leaf-head input[type="checkbox"] { margin-top: 4px; }
input[type="checkbox"]:checked {
  background: var(--blue);
  border-color: var(--blue);
}
input[type="checkbox"]:checked::before {
  content: "";
  width: 9px;
  height: 5px;
  border: solid var(--paper);
  border-width: 0 0 2px 2px;
  transform: translateY(-1px) rotate(-45deg);
}

/* Inline code & code blocks */
.chapter-intro code, .leaf-content code, #references-section code, #footnotes-section code {
  font: 0.82em/1.45 var(--mono);
  background: var(--side);
  border: 1px solid var(--rule);
  padding: 0.08em 0.28em;
  border-radius: 4px;
  overflow-wrap: anywhere;
}

.snippet {
  overflow: hidden;
  margin: 18px 0;
}
.snippet .line {
  background: var(--side);
  border-bottom: 1px solid var(--rule);
  padding: 6px 14px;
  font: 12.5px var(--mono);
  color: var(--muted);
}
.code-lang { text-transform: uppercase; letter-spacing: 0.05em; font-weight: 600; }
.snippet pre {
  overflow-x: auto;
  padding: 14px 16px;
  margin: 0;
  line-height: 1.5;
  background: transparent;
}
.snippet pre code {
  font: 13.5px/1.5 var(--mono);
  background: none;
  border: none;
  padding: 0;
  color: var(--ink);
}

/* Figures & SVGs */
.leaf-content figure, .chapter-intro figure {
  margin: 26px 0;
  padding: 0;
}
.fig-canvas {
  display: flex;
  justify-content: center;
  padding: 14px 12px;
  background: var(--fig-surface);
  border: 1px solid var(--rule);
  border-radius: 10px;
  overflow-x: auto;
}
.mem-svg {
  display: block;
  width: 100%;
  height: auto;
}
figcaption {
  margin-top: 9px;
  font-family: var(--serif);
  font-size: 15px;
  line-height: 1.48;
  color: var(--muted);
  text-align: center;
  padding: 0 8px;
}

/* Tables */
.table-wrap {
  overflow-x: auto;
  -webkit-overflow-scrolling: touch;
  margin: 10px 0;
}
table {
  border-spacing: 0;
  border-collapse: collapse;
  width: 100%;
  font: 14px/1.48 var(--sans);
  font-variant-numeric: tabular-nums;
}
th, td {
  padding: 9px 12px;
  text-align: left;
  vertical-align: top;
}
th {
  background: var(--side);
  font-weight: 600;
  color: var(--ink);
  border-bottom: 1px solid var(--rule-strong);
}
td { border-top: 1px solid var(--rule); }
tbody tr:first-child td { border-top: none; }
table code { font-size: 0.86em; }

/* MathML */
math[display="block"] {
  display: block;
  margin: 18px auto;
  padding: 4px 0;
  overflow-x: auto;
  font-size: 1.03em;
}

/* Footnotes & references */
sup[role="doc-noteref"] a {
  text-decoration: none;
  font: 600 0.72em var(--sans);
  padding: 0 2px;
}
#references-section h2, #footnotes-section h2 {
  font-family: var(--serif);
  font-size: 28px;
  margin: 0 0 16px;
}
#references-section ul, #footnotes-section ol {
  list-style: none;
  padding: 0;
  margin: 0;
  font-family: var(--serif);
  font-size: 15.5px;
  line-height: 1.56;
  color: var(--muted);
}
#references-section li, #footnotes-section li {
  padding: 6px 8px;
  border-radius: 6px;
  margin-bottom: 4px;
}
#references-section li:target, #footnotes-section li:target {
  background: var(--tint);
  color: var(--ink);
}
#references-section .prefix, #footnotes-section sup[role="doc-backlink"] {
  font-family: var(--mono);
  font-size: 12.5px;
  font-weight: 600;
  margin-right: 6px;
}

/* Inline footnote/citation preview popover */
#fn-popover {
  position: fixed;
  bottom: 20px;
  right: 20px;
  max-width: min(460px, calc(100vw - 28px));
  background: var(--panel);
  color: var(--text);
  border: 1px solid var(--rule-strong);
  border-left: 3px solid var(--blue);
  border-radius: 8px;
  padding: 13px 16px;
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.18);
  z-index: 220;
  font-family: var(--serif);
  font-size: 15px;
  line-height: 1.5;
}
.fn-pop-head {
  display: flex;
  justify-content: space-between;
  align-items: center;
  font: 600 12.5px var(--mono);
  color: var(--blue);
  margin-bottom: 6px;
}
#fn-pop-close { font-size: 18px; color: var(--muted); padding: 0 4px; }

#empty {
  padding: 32px 20px;
  text-align: center;
  border: 1px dashed var(--rule-strong);
  border-radius: 10px;
  color: var(--muted);
  margin-top: 32px;
}

.colophon {
  margin-top: 52px;
  padding-top: 18px;
  border-top: 1px solid var(--rule);
  font-size: 13px;
  color: var(--muted);
  display: flex;
  flex-wrap: wrap;
  justify-content: space-between;
  gap: 10px;
}

@media (max-width: 960px) {
  .mobile-header { display: flex; }
  #close { display: inline-flex; margin-left: auto; padding: 4px; }
  aside {
    display: none;
    width: min(320px, 94vw);
    padding-inline: 16px;
  }
  .drawer aside { display: flex; }
  .drawer { overflow: hidden; }
  main { margin: 0; padding: 28px 5vw 80px; }
  html { scroll-padding-top: 64px; }
  .leaf { scroll-margin-top: 64px; }
}

@media (max-width: 640px) {
  #hierarchy-art { display: none; }
  .chapter-intro, .leaf-content { font-size: 17px; }
  .leaf-head h3 { font-size: 20px; }
  .chapter > h2 { font-size: 25px; }
  .card button[aria-controls] { padding: 13px 14px; font-size: 14.5px; }
  .card .body { padding: 4px 12px 14px; }
}

@media print {
  :root, [data-theme="dark"] {
    --paper: #fff; --panel: #fff; --side: #fff; --ink: #000;
    --text: #000; --muted: #333; --blue: #000; --warm: #fff;
    color-scheme: light;
  }
  aside, .mobile-header, #shade, #read-progress, #hierarchy-art,
  .bulk, .collapse-btn, .copy, .meter, .leaf-foot, #fn-popover, #empty {
    display: none !important;
  }
  main { margin: 0; padding: 0; }
  main [hidden] { display: revert !important; }
}
"""


APP_JS = r""""use strict";

const $ = (sel, root = document) => root.querySelector(sel);
const all = (sel, root = document) => [...root.querySelectorAll(sel)];

const ICONS = {
  stack: "M12 3 3 8l9 5 9-5-9-5ZM3 12.5l9 5 9-5M3 17l9 5 9-5",
  search: "M17 10a7 7 0 1 1-14 0 7 7 0 0 1 14 0zm-2 5 6 6",
  close: "M6 6l12 12M6 18 18 6",
  menu: "M3 6h18M3 12h18M3 18h18",
  moon: "M21 14A9 9 0 0 1 10 3a9 9 0 1 0 11 11Z",
  sun: "M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0ZM12 2v2m0 16v2M2 12h2m16 0h2M5 5l1 1m12 12 1 1M5 19l1-1M18 6l1-1",
  export: "M12 3v12m-5-5 5 5 5-5M4 15v5h16v-5",
  import: "M12 15V3m-5 5 5-5 5 5M4 15v5h16v-5",
  reset: "M3 4v6h6M3 10a9 9 0 1 1 2 8",
  external: "M6 18 18 6M7 6h11v11",
  book: "M12 6C9 4 5 4 2 4v15q6-1 10 1 4-2 10-1V4q-6 0-10 2v14",
  grid: "M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z",
  table: "M3 4h18v16H3zM3 9h18M3 14h18M10 9v11",
  tools: "M14 3a6 6 0 0 0-5 8L3 17a2.8 2.8 0 0 0 4 4l6-6a6 6 0 0 0 8-7l-4 4-5-5 4-4Z",
  library: "M4 4v16M9 4v16M14 5l6 14",
  down: "M6 9l6 6 6-6",
  check: "M4 12l5 5L20 6",
  pdf: "M6 2h9l5 5v15H6zM14 2v6h6M9 13h6M9 17h4"
};

const icon = name =>
  `<svg class="icon ${name}" aria-hidden="true" viewBox="0 0 24 24"><path d="${ICONS[name]}"/></svg>`;

// Hydrate icons
for (const [id, name] of Object.entries({
  logo: "stack",
  menu: "menu",
  close: "close",
  clear: "close",
  lens: "search",
  import: "import",
  export: "export",
  reset: "reset"
})) {
  const el = $("#" + id);
  if (el) el.insertAdjacentHTML("afterbegin", icon(name));
}
all("[data-icon]").forEach(el => {
  el.innerHTML = icon(el.dataset.icon);
});
all(".collapse-btn").forEach(btn => {
  btn.innerHTML = icon("down");
});
all(".source-link").forEach(a => {
  a.insertAdjacentHTML("beforeend", icon("external"));
});

// Draw layered memory-hierarchy blueprint SVG in hero
function drawHierarchyArt() {
  const svg = $("#hierarchy-art");
  if (!svg) return;
  const cx = 102;
  const tiers = [
    { y: 20, w: 38, label: "L1 / Regs", lat: "1 ns", accent: true },
    { y: 50, w: 54, label: "L2 / L3", lat: "4–15 ns", accent: false },
    { y: 80, w: 70, label: "DDR5 / HBM", lat: "75 ns", accent: false },
    { y: 110, w: 86, label: "NVMe / CXL", lat: "220 ns–100 µs", accent: false }
  ];
  const layers = tiers.map(t => {
    const x = cx - t.w;
    const fill = t.accent ? "var(--tint)" : "var(--panel)";
    const stroke = t.accent ? "var(--accent)" : "currentColor";
    return `<g>
      <rect x="${x}" y="${t.y}" width="${t.w * 2}" height="22" rx="4" fill="${fill}" stroke="${stroke}" stroke-width="${t.accent ? 1.6 : 1.1}"/>
      <text x="${cx}" y="${t.y + 14.5}" text-anchor="middle" font-family="ui-monospace, monospace" font-size="9.5" fill="var(--ink)" font-weight="${t.accent ? 700 : 500}">${t.label}</text>
      <text x="${cx + t.w + 8}" y="${t.y + 14.5}" font-family="ui-monospace, monospace" font-size="8.6" fill="var(--muted)">${t.lat}</text>
    </g>`;
  }).join("");
  svg.innerHTML = `
    <defs>
      <pattern id="mem-dots" width="10" height="10" patternUnits="userSpaceOnUse">
        <circle cx="2" cy="2" r="0.7" fill="currentColor"/>
      </pattern>
    </defs>
    <rect width="280" height="162" rx="8" fill="url(#mem-dots)" opacity="0.22"/>
    <line x1="${cx}" y1="42" x2="${cx}" y2="50" stroke="currentColor" stroke-width="1.2"/>
    <line x1="${cx}" y1="72" x2="${cx}" y2="80" stroke="currentColor" stroke-width="1.2"/>
    <line x1="${cx}" y1="102" x2="${cx}" y2="110" stroke="currentColor" stroke-width="1.2"/>
    ${layers}
    <text x="140" y="150" text-anchor="middle" font-family="ui-monospace, monospace" font-size="8.5" fill="var(--muted)">CAPACITY ↑ · LATENCY ↑ · BANDWIDTH ↓</text>
  `;
}
drawHierarchyArt();

// State & persistence
const STORAGE_KEY = "memory-2026-monograph:v2.2";
const leafChecks = all("input.leaf-check");
const labChecks = all("input.lab-check");
const chapters = all("section.chapter");
const leaves = all("article.leaf");
const collapsibleBtns = all("main [aria-controls]");
const systemDark = matchMedia("(prefers-color-scheme: dark)");

const DEFAULTS = {
  version: 1,
  checked: [],
  labs: [],
  theme: "system",
  collapsed: ["card-labs"]
};

let state = { ...DEFAULTS };
let filter = "All";
let feedbackTimer;

function feedback(msg) {
  const el = $("#feedback");
  if (!el) return;
  el.textContent = msg;
  clearTimeout(feedbackTimer);
  feedbackTimer = setTimeout(() => { el.textContent = ""; }, 5000);
}

function validateState(value) {
  const validIds = (list, els) =>
    Array.isArray(list) &&
    new Set(list).size === list.length &&
    list.every(id => els.some(el => el.id === id));
  const bodies = all(".body");
  if (
    value?.version !== 1 ||
    !["system", "light", "dark"].includes(value.theme) ||
    !validIds(value.checked, leafChecks) ||
    !validIds(value.labs ?? [], labChecks) ||
    !validIds(value.collapsed, bodies)
  ) {
    throw new Error("Invalid backup");
  }
  return {
    version: 1,
    checked: value.checked,
    labs: value.labs ?? [],
    theme: value.theme,
    collapsed: value.collapsed
  };
}

try {
  const raw = localStorage.getItem(STORAGE_KEY);
  if (raw) {
    const parsed = JSON.parse(raw);
    const validLeafIds = new Set(leafChecks.map(i => i.id));
    const validLabIds = new Set(labChecks.map(i => i.id));
    const validBodyIds = new Set(all(".body").map(b => b.id));
    parsed.checked = (parsed.checked || []).filter(id => validLeafIds.has(id));
    parsed.labs = (parsed.labs || []).filter(id => validLabIds.has(id));
    parsed.collapsed = (parsed.collapsed || []).filter(id => validBodyIds.has(id));
    state = validateState(parsed);
  }
} catch {
  feedback("Could not load saved progress.");
}

function save() {
  state.checked = leafChecks.filter(i => i.checked).map(i => i.id);
  state.labs = labChecks.filter(i => i.checked).map(i => i.id);
  state.collapsed = all(".body").filter(b => b.hidden).map(b => b.id);
  try {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(state));
  } catch {
    feedback("Storage unavailable. Export JSON to keep your progress.");
  }
}

// Theme
function applyTheme() {
  const dark = state.theme === "system" ? systemDark.matches : state.theme === "dark";
  document.documentElement.dataset.theme = dark ? "dark" : "light";
  const btn = $("#theme");
  if (btn) btn.innerHTML = dark ? icon("sun") + "Light theme" : icon("moon") + "Dark theme";
}
systemDark.addEventListener("change", applyTheme);
$("#theme").addEventListener("click", () => {
  state.theme = document.documentElement.dataset.theme === "dark" ? "light" : "dark";
  applyTheme();
  save();
});

// Collapsible cards & chapters
function setCollapsed(id, collapsed) {
  const body = $("#" + id);
  const btn = $(`[aria-controls="${id}"]`);
  if (!body || !btn) return;
  body.hidden = collapsed;
  btn.setAttribute("aria-expanded", String(!collapsed));
}

collapsibleBtns.forEach(btn => {
  btn.addEventListener("click", () => {
    const id = btn.getAttribute("aria-controls");
    const body = $("#" + id);
    if (!body) return;
    setCollapsed(id, !body.hidden);
    save();
  });
});

// Sync top & bottom checkboxes on each leaf
function syncLeafUI(leafCheck) {
  const leaf = leafCheck.closest("article.leaf");
  if (leaf) leaf.classList.toggle("is-done", leafCheck.checked);
  const mirror = $(`input.leaf-mirror[data-mirror="${leafCheck.id}"]`);
  if (mirror) mirror.checked = leafCheck.checked;
}

leafChecks.forEach(chk => {
  chk.addEventListener("change", () => {
    syncLeafUI(chk);
    save();
    updateProgress();
    applyFilters();
  });
});

all("input.leaf-mirror").forEach(mirror => {
  mirror.addEventListener("change", () => {
    const primary = $("#" + mirror.dataset.mirror);
    if (!primary) return;
    primary.checked = mirror.checked;
    syncLeafUI(primary);
    save();
    updateProgress();
    applyFilters();
  });
});

labChecks.forEach(chk => {
  chk.addEventListener("change", () => {
    save();
    updateProgress();
  });
});

// Bulk check/uncheck per chapter
all("button.bulk").forEach(btn => {
  btn.addEventListener("click", () => {
    const ch = $("#" + btn.dataset.chapter);
    if (!ch) return;
    const boxes = all("input.leaf-check", ch);
    const nextVal = !boxes.every(b => b.checked);
    boxes.forEach(b => {
      b.checked = nextVal;
      syncLeafUI(b);
    });
    save();
    updateProgress();
    applyFilters();
  });
});

// Progress bars, counters, and "Continue reading" CTA
function formatMins(mins) {
  if (mins <= 0) return "all read";
  if (mins < 60) return `~${mins}m left`;
  const h = Math.floor(mins / 60);
  const m = mins % 60;
  return m ? `~${h}h ${m}m left` : `~${h}h left`;
}

function updateProgress() {
  const total = leafChecks.length;
  const done = leafChecks.filter(i => i.checked).length;
  const pct = total ? Math.round((done * 100) / total) : 0;
  const remMins = leaves.reduce((acc, el) => {
    const chk = el.querySelector("input.leaf-check");
    return acc + (chk && chk.checked ? 0 : Number(el.dataset.mins || 0));
  }, 0);

  $("#overall").max = total;
  $("#overall").value = done;
  $("#percent").textContent = pct + "%";
  $("#total").textContent = `${done} / ${total} sections · ${formatMins(remMins)}`;
  const mp = $("#mobile-pct");
  if (mp) mp.textContent = `${pct}% (${done}/${total})`;

  const roadmapPill = $("#roadmap-pill");
  if (roadmapPill) {
    roadmapPill.textContent = `${done} / ${total} read`;
    roadmapPill.classList.toggle("done", done === total && total > 0);
  }

  // Labs pill
  const labsDone = labChecks.filter(i => i.checked).length;
  const labsPill = $("#labs-pill");
  if (labsPill) {
    labsPill.textContent = `${labsDone} / ${labChecks.length} run`;
    labsPill.classList.toggle("done", labsDone === labChecks.length && labChecks.length > 0);
  }

  // Per-chapter bars & sidebar badges
  for (const ch of chapters) {
    const boxes = all("input.leaf-check", ch);
    const cDone = boxes.filter(b => b.checked).length;
    const cTotal = boxes.length;
    const complete = cDone === cTotal && cTotal > 0;
    const bar = ch.querySelector(".meter progress");
    if (bar) {
      bar.max = cTotal;
      bar.value = cDone;
      bar.nextElementSibling.textContent = `${cDone} / ${cTotal} read`;
    }
    const bulk = ch.querySelector("button.bulk");
    if (bulk) bulk.textContent = complete ? "Uncheck all" : "Check all";

    const badge = $(`[data-ch-badge="${ch.id}"]`);
    if (badge) {
      badge.classList.toggle("done", complete);
      badge.innerHTML = (complete ? icon("check") : "") + `${cDone}/${cTotal}`;
    }
    const mapCell = $(`[data-map-progress="${ch.id}"]`);
    if (mapCell) {
      mapCell.classList.toggle("done", complete);
      mapCell.textContent = `${cDone}/${cTotal}`;
    }
  }

  // Smart Continue Reading CTA
  const cta = $("#continue-btn");
  if (cta) {
    const firstUnread = leaves.find(el => !el.querySelector("input.leaf-check")?.checked);
    if (!firstUnread) {
      cta.href = "#overview";
      cta.textContent = `All ${total} sections read: review roadmap`;
    } else if (done === 0) {
      cta.href = "#" + firstUnread.id;
      cta.textContent = `Start reading: ${firstUnread.dataset.title} →`;
    } else {
      cta.href = "#" + firstUnread.id;
      cta.textContent = `Continue: ${firstUnread.dataset.title} →`;
    }
  }
}

// Search & All / Open / Done filters
const leafIndex = leaves.map(el => ({
  el,
  ch: el.closest("section.chapter"),
  chk: el.querySelector("input.leaf-check"),
  text: (el.textContent + " " + (el.closest("section.chapter")?.querySelector("h2")?.textContent || "")).toLowerCase()
}));

const searchInput = $("#search");
const clearBtn = $("#clear");
const filterBtns = all(".filters button");

function applyFilters() {
  const q = searchInput.value.trim().toLowerCase();
  clearBtn.hidden = !q;

  let matchedLeaves = 0;
  const visibleChapters = new Set();

  for (const item of leafIndex) {
    const statusOk =
      filter === "All" ||
      (filter === "Open" && !item.chk.checked) ||
      (filter === "Done" && item.chk.checked);
    const searchOk = !q || item.text.includes(q);
    const show = statusOk && searchOk;
    item.el.hidden = !show;
    if (show) {
      matchedLeaves++;
      if (item.ch) visibleChapters.add(item.ch);
    }
  }

  for (const ch of chapters) {
    const showCh = visibleChapters.has(ch);
    ch.hidden = !showCh;
    // Expand matching chapters automatically while searching
    if (q && showCh) {
      const body = ch.querySelector(".chapter-body");
      if (body && body.hidden) setCollapsed(body.id, false);
    }
  }

  const refSec = $("#references-section");
  const fnSec = $("#footnotes-section");
  const hideBack = filter !== "All" || Boolean(q);
  if (refSec) refSec.hidden = hideBack && !(q && refSec.textContent.toLowerCase().includes(q));
  if (fnSec) fnSec.hidden = hideBack && !(q && fnSec.textContent.toLowerCase().includes(q));

  const empty = $("#empty");
  if (empty) empty.hidden = matchedLeaves > 0;

  const summary = $("#summary");
  if (summary) {
    if (q || filter !== "All") {
      const label = matchedLeaves === 1 ? "section" : "sections";
      summary.textContent = q
        ? `${matchedLeaves} ${label} match "${searchInput.value.trim()}"`
        : `Showing ${matchedLeaves} ${filter.toLowerCase()} ${label}`;
    } else {
      summary.textContent = "";
    }
  }
}

filterBtns.forEach(btn => {
  btn.addEventListener("click", () => {
    filter = btn.textContent.trim();
    filterBtns.forEach(b => b.setAttribute("aria-pressed", String(b === btn)));
    applyFilters();
  });
});

let searchTimer;
searchInput.addEventListener("input", () => {
  clearTimeout(searchTimer);
  searchTimer = setTimeout(applyFilters, 120);
});
clearBtn.addEventListener("click", () => {
  searchInput.value = "";
  applyFilters();
  searchInput.focus();
});

// Safe jump helper: reveals hidden/collapsed target sections automatically
function jump(targetId) {
  const target = document.getElementById(targetId);
  if (!target) return;
  if (target.closest("[hidden]")) {
    const chBody = target.closest(".chapter-body");
    if (chBody && chBody.hidden) {
      setCollapsed(chBody.id, false);
      save();
    }
    const cardBody = target.closest(".card .body");
    if (cardBody && cardBody.hidden) {
      setCollapsed(cardBody.id, false);
      save();
    }
    if (target.closest("[hidden]")) {
      filter = "All";
      filterBtns.forEach(b => b.setAttribute("aria-pressed", String(b.textContent.trim() === "All")));
      searchInput.value = "";
      applyFilters();
    }
  }
  closeDrawer();
  target.scrollIntoView({ behavior: "smooth", block: "start" });
  history.replaceState(null, "", "#" + targetId);
}

// Clickable roadmap rows and sidebar links
all("tr[data-jump]").forEach(row => {
  row.addEventListener("click", e => {
    if (e.target.closest("a, input, button")) return;
    jump(row.dataset.jump);
  });
});

all('a[href^="#"]').forEach(a => {
  if (a.matches('sup[role="doc-noteref"] a, a[role="doc-biblioref"], .heading-anchor')) return;
  a.addEventListener("click", e => {
    if (e.metaKey || e.ctrlKey || e.shiftKey) return;
    const href = a.getAttribute("href");
    if (!href || href === "#") return;
    const id = href.slice(1);
    if (!document.getElementById(id)) return;
    e.preventDefault();
    jump(id);
  });
});

// Mobile drawer
const shade = $("#shade");
function openDrawer() {
  document.body.classList.add("drawer");
  shade.hidden = false;
  $("#menu").setAttribute("aria-expanded", "true");
}
function closeDrawer() {
  document.body.classList.remove("drawer");
  shade.hidden = true;
  $("#menu").setAttribute("aria-expanded", "false");
}
$("#menu").addEventListener("click", openDrawer);
$("#close").addEventListener("click", closeDrawer);
shade.addEventListener("click", closeDrawer);

// Active section highlight in sidebar nav
const navSections = all("#overview, section.chapter, #references-section, #footnotes-section");
const navLinks = new Map(all("aside nav a[data-nav]").map(a => [a.dataset.nav, a]));
let currentNav = null;
if ("IntersectionObserver" in window && navSections.length) {
  const io = new IntersectionObserver(entries => {
    for (const entry of entries) {
      if (entry.isIntersecting) {
        if (currentNav && navLinks.has(currentNav)) navLinks.get(currentNav).removeAttribute("aria-current");
        currentNav = entry.target.id;
        if (navLinks.has(currentNav)) navLinks.get(currentNav).setAttribute("aria-current", "location");
      }
    }
  }, { rootMargin: "-10% 0px -75% 0px", threshold: 0 });
  navSections.forEach(s => io.observe(s));
}

// Top scroll progress hairline
const readBar = $("#read-progress");
window.addEventListener("scroll", () => {
  const max = document.documentElement.scrollHeight - window.innerHeight;
  const pct = max > 0 ? Math.min(100, Math.max(0, (window.scrollY / max) * 100)) : 0;
  readBar.style.width = pct.toFixed(2) + "%";
}, { passive: true });

// Code copy buttons
all(".snippet .copy").forEach(btn => {
  btn.addEventListener("click", () => {
    const code = btn.closest(".snippet")?.querySelector("pre code");
    if (!code) return;
    navigator.clipboard.writeText(code.textContent).then(() => {
      btn.textContent = "Copied";
      setTimeout(() => { btn.textContent = "Copy"; }, 1400);
    }).catch(() => {
      feedback("Clipboard unavailable.");
    });
  });
});

// Footnote & citation preview popover
const pop = $("#fn-popover");
const popTitle = $("#fn-pop-title");
const popBody = $("#fn-pop-body");
$("#fn-pop-close").addEventListener("click", () => { pop.hidden = true; });
popBody.addEventListener("click", e => {
  const link = e.target.closest('a[href^="#"]');
  if (link) {
    pop.hidden = true;
    e.preventDefault();
    jump(link.getAttribute("href").slice(1));
  }
});
document.addEventListener("keydown", e => {
  if (e.key === "Escape") {
    pop.hidden = true;
    closeDrawer();
  }
});
all('sup[role="doc-noteref"] a, a[role="doc-biblioref"]').forEach(a => {
  a.addEventListener("click", e => {
    if (e.metaKey || e.ctrlKey || e.shiftKey) return;
    const href = a.getAttribute("href");
    if (!href || !href.startsWith("#")) return;
    const target = document.getElementById(href.slice(1));
    if (!target) return;
    e.preventDefault();
    const clone = target.cloneNode(true);
    const back = clone.querySelector('[role="doc-backlink"]');
    if (back) back.remove();
    popTitle.textContent =
      a.getAttribute("role") === "doc-biblioref"
        ? "Reference " + a.textContent
        : "Footnote " + a.textContent;
    popBody.innerHTML =
      clone.innerHTML +
      ` <a href="${href}" style="font:600 12.5px var(--sans);margin-left:6px;">Jump ↓</a>`;
    pop.hidden = false;
  });
});

// Export / Import JSON & Reset progress
$("#export").addEventListener("click", () => {
  save();
  const blob = new Blob([JSON.stringify(state, null, 2) + "\n"], { type: "application/json" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = "memory-2026-progress.json";
  a.click();
  URL.revokeObjectURL(url);
  feedback("Exported progress JSON.");
});

$("#import").addEventListener("click", () => $("#file").click());
$("#file").addEventListener("change", async e => {
  const file = e.target.files[0];
  if (!file) return;
  e.target.value = "";
  try {
    state = validateState(JSON.parse(await file.text()));
  } catch {
    feedback("Invalid backup. Choose a JSON file exported from this book.");
    return;
  }
  restore();
  save();
  feedback("Imported reading progress and preferences.");
});

function confirmReset(show) {
  $("#reset").hidden = show;
  $("#confirm").hidden = !show;
  $(show ? "#no" : "#reset").focus();
}
$("#reset").addEventListener("click", () => confirmReset(true));
$("#no").addEventListener("click", () => confirmReset(false));
$("#yes").addEventListener("click", () => {
  leafChecks.forEach(c => { c.checked = false; syncLeafUI(c); });
  labChecks.forEach(c => { c.checked = false; });
  confirmReset(false);
  save();
  updateProgress();
  applyFilters();
  feedback("Progress cleared.");
});

function restore() {
  const checkedSet = new Set(state.checked);
  const labSet = new Set(state.labs);
  const collapsedSet = new Set(state.collapsed);
  leafChecks.forEach(c => { c.checked = checkedSet.has(c.id); syncLeafUI(c); });
  labChecks.forEach(c => { c.checked = labSet.has(c.id); });
  all(".body").forEach(b => setCollapsed(b.id, collapsedSet.has(b.id)));
  applyTheme();
  updateProgress();
  applyFilters();
}

restore();
if (location.hash) jump(location.hash.slice(1));
"""


PAGE_TEMPLATE = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{title}</title>
  <meta name="description" content="{description}">
  <meta name="author" content="{author}">
  <meta property="og:title" content="{title}">
  <meta property="og:description" content="{description}">
  <meta property="og:type" content="book">
  <meta property="og:url" content="{site_url}">
  <meta name="twitter:card" content="summary">
  <meta name="twitter:title" content="{title}">
  <meta name="twitter:description" content="{description}">
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&family=JetBrains+Mono:wght@400;500;600&family=Newsreader:ital,opsz,wght@0,6..72,400;0,6..72,600;0,6..72,700;1,6..72,400&display=swap" rel="stylesheet">
  <style>
{typst_css}
  </style>
  <link rel="stylesheet" href="styles.css">
  <script>
    (function () {{
      try {{
        var s = JSON.parse(localStorage.getItem("memory-2026-monograph:v2.2") || "{{}}");
        var dark = s.theme === "dark" || ((!s.theme || s.theme === "system") && matchMedia("(prefers-color-scheme: dark)").matches);
        document.documentElement.dataset.theme = dark ? "dark" : "light";
      }} catch (e) {{}}
    }})();
  </script>
  <script defer src="app.js"></script>
</head>
<body>
  <div id="read-progress" aria-hidden="true"></div>

  <header class="mobile-header">
    <button type="button" id="menu" aria-label="Open navigation" aria-controls="sidebar" aria-expanded="false"></button>
    <span>Memory in 2026</span>
    <span class="mobile-pct" id="mobile-pct">0%</span>
  </header>

  <div id="shade" hidden></div>

  <aside id="sidebar" aria-label="Reading tracker and navigation">
    <div class="brand">
      <a href="#overview"><span id="logo"></span><span>Memory in 2026</span></a>
      <button type="button" id="close" aria-label="Close navigation"></button>
    </div>

    <div class="line"><strong>Reading progress</strong><b id="percent">0%</b></div>
    <progress id="overall" max="{leaf_count}" value="0" aria-label="Overall reading progress"></progress>
    <div id="total">0 / {leaf_count} sections</div>

    <div class="filters" role="group" aria-label="Filter sections">
      <button type="button" aria-pressed="true">All</button>
      <button type="button" aria-pressed="false">Open</button>
      <button type="button" aria-pressed="false">Done</button>
    </div>

    <div class="search">
      <span id="lens"></span>
      <input id="search" type="search" aria-label="Search monograph" placeholder="Search sections &amp; terms" autocomplete="off">
      <button type="button" id="clear" aria-label="Clear search" hidden></button>
    </div>
    <div id="summary" role="status"></div>

    <nav aria-label="Chapters">
      {nav_html}
    </nav>

    <footer>
      <div class="files">
        <a href="./{pdf_filename}"><span data-icon="pdf"></span>PDF (70 pp.)</a>
        <a href="{repo_url}" target="_blank" rel="noopener noreferrer"><span data-icon="external"></span>GitHub</a>
      </div>
      <button type="button" id="theme"></button>
      <div class="files">
        <button type="button" id="export">Export JSON</button>
        <button type="button" id="import">Import JSON</button>
      </div>
      <input type="file" id="file" accept=".json,application/json" hidden>
      <button type="button" id="reset">Reset progress</button>
      <div id="confirm" hidden>Clear all checks? <button type="button" id="yes">Reset</button><button type="button" id="no">Cancel</button></div>
      <div id="feedback" role="status"></div>
    </footer>
  </aside>

  <main>
    <section id="overview">
      <div class="hero">
        <div class="line">
          <span class="eyebrow" id="edition">{version} · Online Edition</span>
          <div class="hero-links-top">
            <a class="source-link" href="./{pdf_filename}">{pdf_filename}</a>
            <a class="source-link" href="{repo_url}" target="_blank" rel="noopener noreferrer">GitHub</a>
          </div>
        </div>
        <div class="cover">
          <h1>{title}</h1>
          <svg id="hierarchy-art" aria-hidden="true" viewBox="0 0 280 162"></svg>
        </div>
        <p class="hero-intro">
          An empirical 2026 systems monograph by <strong>{author}</strong> ({date}) covering DRAM, CPU caches, virtual memory, instruction frontends, multicore coherence, Linux I/O and reclaim, GPUs, compiler aliasing, performance tools, and CXL, backed by portable C11 microbenchmarks, 122 figures, tables, and listings, and {leaf_count} checkable study sections.
        </p>
        <div class="hero-cta">
          <a class="btn-primary" id="continue-btn" href="#ch-01">Start reading →</a>
          <a class="btn-secondary" href="./{pdf_filename}">Download PDF ({version}, 70 pp.)</a>
          <a class="btn-secondary" href="{release_url}" target="_blank" rel="noopener noreferrer">Release {release_tag}</a>
        </div>
        <p class="hero-license">
          Copyright © 2026 {author} · Prose &amp; figures: CC BY-SA 4.0 · Code &amp; benchmarks: MIT · Check off sections as you read; progress stays in your browser and exports as JSON.
        </p>
      </div>
{overview_cards}
    </section>

    <div id="chapters">
{chapters_html}
    </div>

{bib_html}
{endnotes_html}

    <p id="empty" hidden>No matching sections. Try clearing your search or switching the filter back to All.</p>

    <footer class="colophon">
      <span>{title} ({version}) · {author}</span>
      <span><a href="./{pdf_filename}">PDF Edition</a> · <a href="{repo_url}" target="_blank" rel="noopener noreferrer">GitHub</a> · <a href="#overview">Back to top</a></span>
    </footer>
  </main>

  <div id="fn-popover" role="dialog" aria-live="polite" hidden>
    <div class="fn-pop-head">
      <span id="fn-pop-title">Note</span>
      <button type="button" id="fn-pop-close" aria-label="Close note">×</button>
    </div>
    <div id="fn-pop-body"></div>
  </div>
</body>
</html>
"""


def main() -> None:
    repo = Path(__file__).resolve().parent.parent
    ap = argparse.ArgumentParser(description="Build the GitHub Pages online monograph & tracker.")
    ap.add_argument("--src", type=Path, default=repo / "book" / "web.typ")
    ap.add_argument("--out-dir", type=Path, default=repo / "docs")
    ap.add_argument("--title", default="What Every Programmer Needs to Know About Memory in 2026")
    ap.add_argument("--author", default="knmn2000")
    ap.add_argument("--date", default="December 2026")
    ap.add_argument("--version", default="Version 2.2")
    ap.add_argument("--release-tag", default="v2.2")
    ap.add_argument("--pdf-filename", default="memory-2026-v2.2.pdf")
    ap.add_argument(
        "--repo-url",
        default="https://github.com/knmn2000/what-every-programmer-needs-to-know-about-memory-2026",
    )
    ap.add_argument(
        "--site-url",
        default="https://knmn2000.github.io/what-every-programmer-needs-to-know-about-memory-2026/",
    )
    args = ap.parse_args()

    raw_html = compile_raw_html(repo, args.src, repo / "book" / "build" / "raw_web.html")
    typst_css, raw_body = extract_parts(raw_html)
    raw_body, svg_count = externalize_svgs(raw_body, args.out_dir / "figures")
    chapters_html, chapters, all_leaves, bib_html, endnotes_html = parse_and_structure(raw_body)
    nav_html = render_sidebar_nav(chapters)
    overview_cards = render_overview_cards(chapters, args.repo_url)

    description = (
        "An empirical 2026 systems monograph with interactive reading progress tracking, "
        "portable C11 microbenchmarks, and 122 figures, tables, and listings."
    )

    page = PAGE_TEMPLATE.format(
        title=html.escape(args.title),
        description=html.escape(description, quote=True),
        author=html.escape(args.author),
        date=html.escape(args.date),
        version=html.escape(args.version),
        release_tag=html.escape(args.release_tag),
        pdf_filename=html.escape(args.pdf_filename, quote=True),
        repo_url=html.escape(args.repo_url, quote=True),
        release_url=html.escape(f"{args.repo_url}/releases/tag/{args.release_tag}", quote=True),
        site_url=html.escape(args.site_url, quote=True),
        typst_css=typst_css,
        leaf_count=len(all_leaves),
        nav_html=nav_html,
        overview_cards=overview_cards,
        chapters_html=chapters_html,
        bib_html=bib_html,
        endnotes_html=endnotes_html,
    )

    args.out_dir.mkdir(parents=True, exist_ok=True)
    (args.out_dir / "index.html").write_text(page, encoding="utf-8")
    (args.out_dir / "styles.css").write_text(STYLES_CSS, encoding="utf-8")
    (args.out_dir / "app.js").write_text(APP_JS, encoding="utf-8")
    (args.out_dir / ".nojekyll").write_text("", encoding="utf-8")

    total_mins = sum(c["mins"] for c in chapters)
    print(
        f"Built {args.out_dir / 'index.html'} ({len(page):,} bytes), "
        f"styles.css ({len(STYLES_CSS):,} bytes), app.js ({len(APP_JS):,} bytes), "
        f"{svg_count} SVGs, {len(chapters)} chapters, {len(all_leaves)} checkable sections (~{total_mins} min), "
        f"{len(BENCHMARK_LABS)} benchmark labs."
    )


if __name__ == "__main__":
    main()
