#!/usr/bin/env python3
"""Build the GitHub Pages HTML web edition from `book/web.typ`.

Compiles `book/web.typ` with Typst's native HTML backend, externalizes every
vector diagram/plot SVG into `docs/figures/`, wraps tables and code blocks for
responsive reading, generates a linked sidebar Table of Contents, and writes
`docs/index.html` plus `docs/.nojekyll`.
"""

from __future__ import annotations

import argparse
import html
import re
import shutil
import subprocess
import sys
from pathlib import Path


def slugify(text: str) -> str:
    plain = re.sub(r"<[^>]+>", "", text)
    plain = html.unescape(plain).lower()
    plain = re.sub(r"[^a-z0-9]+", "-", plain).strip("-")
    return plain or "section"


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

            # Remove Typst's inline em-sizing style so the standalone SVG scales cleanly via viewBox.
            svg = re.sub(r'\s+style="[^"]*"', "", svg, count=1)
            # Ensure width/height match padded viewBox in px for crisp aspect-ratio reservation.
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


def enhance_body(body: str) -> tuple[str, list[dict[str, str]]]:
    # 1. Wrap tables in responsive scroll containers.
    body = re.sub(
        r"(<table\b.*?</table>)",
        r'<div class="table-wrap">\1</div>',
        body,
        flags=re.S,
    )

    # 2. Add copy button and language badge to `.mem-code` blocks.
    def repl_code(m: re.Match[str]) -> str:
        inner = m.group(1)
        lang_m = re.search(r'data-lang="([^"]+)"', inner)
        lang = lang_m.group(1) if lang_m else ""
        lang_badge = f'<span class="code-lang">{html.escape(lang)}</span>' if lang else "<span></span>"
        return (
            '<div class="mem-code">'
            f'<div class="code-bar">{lang_badge}'
            '<button type="button" class="copy-btn" aria-label="Copy code">Copy</button>'
            "</div>"
            f"{inner}"
            "</div>"
        )

    body = re.sub(r'<div class="mem-code">(.*?)</div>', repl_code, body, flags=re.S)

    # 3. Give the endnotes section a visible heading so it appears cleanly in the TOC.
    body = body.replace(
        '<section role="doc-endnotes">',
        '<section role="doc-endnotes"><h2 id="footnotes">Footnotes</h2>',
        1,
    )

    # 4. Ensure every h2 and h3 has a stable id, append a permalink anchor, and collect TOC items.
    seen_ids: set[str] = set()
    toc_items: list[dict[str, str]] = []

    def repl_heading(m: re.Match[str]) -> str:
        tag, attrs, content = m.group(1), m.group(2), m.group(3)
        id_m = re.search(r'\bid="([^"]+)"', attrs)
        if id_m:
            hid = id_m.group(1)
        else:
            base = slugify(content)
            hid = base
            i = 2
            while hid in seen_ids:
                hid = f"{base}-{i}"
                i += 1
            attrs = f'{attrs} id="{hid}"'
        seen_ids.add(hid)

        plain_title = re.sub(r"<[^>]+>", "", content).strip()
        toc_items.append({"level": tag, "id": hid, "title": plain_title})
        anchor = f'<a class="heading-anchor" href="#{hid}" aria-label="Link to section">#</a>'
        return f"<{tag}{attrs}>{content}{anchor}</{tag}>"

    body = re.sub(r"<(h[23])([^>]*)>(.*?)</\1>", repl_heading, body, flags=re.S)
    return body, toc_items


def render_toc(toc_items: list[dict[str, str]]) -> str:
    parts: list[str] = []
    in_group = False
    for item in toc_items:
        lvl = item["level"]
        hid = html.escape(item["id"], quote=True)
        title = html.escape(html.unescape(item["title"]))
        if lvl == "h2":
            if in_group:
                parts.append("</ul></div>")
            parts.append(
                f'<div class="toc-group">'
                f'<a class="toc-h2" href="#{hid}" data-toc-id="{hid}">{title}</a>'
                f'<ul class="toc-sub">'
            )
            in_group = True
        else:
            if not in_group:
                parts.append('<div class="toc-group"><ul class="toc-sub">')
                in_group = True
            parts.append(
                f'<li><a class="toc-h3" href="#{hid}" data-toc-id="{hid}">{title}</a></li>'
            )
    if in_group:
        parts.append("</ul></div>")
    return "\n".join(parts)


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
  <link href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500&family=Newsreader:ital,opsz,wght@0,6..72,400;0,6..72,600;0,6..72,700;1,6..72,400&family=Inter:wght@400;500;600&display=swap" rel="stylesheet">
  <style>
{typst_css}
  </style>
  <style>
    :root {{
      --bg: #fffefb;
      --bg-sidebar: #f8f7f3;
      --bg-code: #f6f5f1;
      --bg-code-bar: #eeece6;
      --bg-hover: #efede6;
      --ink: #191918;
      --ink-muted: #575652;
      --ink-faint: #7a7872;
      --heading: #0b5d9e;
      --link: #0b5d9e;
      --accent: #9b2c2c;
      --border: #e3e0d8;
      --border-strong: #c8c4b8;
      --fig-surface: #ffffff;
      --shadow: 0 1px 3px rgba(0, 0, 0, 0.06);
      --font-serif: "Newsreader", "Iowan Old Style", "Palatino Linotype", Georgia, serif;
      --font-sans: "Inter", -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      --font-mono: "JetBrains Mono", "DejaVu Sans Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
      --sidebar-w: 292px;
      --content-max: 740px;
    }}

    [data-theme="dark"] {{
      --bg: #121417;
      --bg-sidebar: #171a1f;
      --bg-code: #1b1f26;
      --bg-code-bar: #222731;
      --bg-hover: #232832;
      --ink: #e5e7eb;
      --ink-muted: #a1a8b3;
      --ink-faint: #7d8592;
      --heading: #6db3f2;
      --link: #6db3f2;
      --accent: #f08080;
      --border: #2a303a;
      --border-strong: #3d4554;
      --fig-surface: #fafaf8;
      --shadow: 0 1px 4px rgba(0, 0, 0, 0.35);
    }}

    * {{ box-sizing: border-box; }}

    html {{
      scroll-behavior: smooth;
      scroll-padding-top: 4.5rem;
      background: var(--bg);
      color: var(--ink);
    }}

    body {{
      margin: 0;
      background: var(--bg);
      color: var(--ink);
      font-family: var(--font-serif);
      font-size: 18.5px;
      line-height: 1.66;
      -webkit-font-smoothing: antialiased;
      text-rendering: optimizeLegibility;
    }}

    /* Subtle top reading progress bar */
    #read-progress {{
      position: fixed;
      top: 0;
      left: 0;
      height: 2.5px;
      width: 0%;
      background: var(--heading);
      z-index: 200;
      transition: width 80ms linear;
    }}

    /* Mobile top bar */
    .mobile-bar {{
      display: none;
      position: sticky;
      top: 0;
      z-index: 120;
      background: var(--bg-sidebar);
      border-bottom: 1px solid var(--border);
      padding: 0.6rem 1rem;
      align-items: center;
      justify-content: space-between;
      gap: 0.75rem;
      font-family: var(--font-sans);
    }}

    .mobile-title {{
      font-size: 0.86rem;
      font-weight: 600;
      color: var(--ink);
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
      text-decoration: none;
    }}

    .icon-btn {{
      display: inline-flex;
      align-items: center;
      justify-content: center;
      gap: 0.35rem;
      border: 1px solid var(--border-strong);
      background: var(--bg);
      color: var(--ink);
      border-radius: 6px;
      padding: 0.35rem 0.62rem;
      font-family: var(--font-sans);
      font-size: 0.8rem;
      font-weight: 500;
      cursor: pointer;
      text-decoration: none;
      line-height: 1.2;
    }}
    .icon-btn:hover {{ background: var(--bg-hover); }}

    .layout {{
      display: flex;
      min-height: 100vh;
    }}

    /* Sticky sidebar TOC */
    .sidebar {{
      position: fixed;
      top: 0;
      left: 0;
      bottom: 0;
      width: var(--sidebar-w);
      background: var(--bg-sidebar);
      border-right: 1px solid var(--border);
      display: flex;
      flex-direction: column;
      z-index: 150;
      font-family: var(--font-sans);
    }}

    .sidebar-head {{
      padding: 1.1rem 1rem 0.8rem;
      border-bottom: 1px solid var(--border);
    }}

    .sidebar-brand {{
      display: block;
      font-family: var(--font-serif);
      font-size: 1.02rem;
      font-weight: 700;
      line-height: 1.28;
      color: var(--ink);
      text-decoration: none;
      margin-bottom: 0.45rem;
    }}

    .sidebar-meta {{
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 0.5rem;
      font-size: 0.74rem;
      color: var(--ink-muted);
      margin-bottom: 0.7rem;
    }}

    .badge {{
      display: inline-block;
      padding: 0.12rem 0.45rem;
      border-radius: 4px;
      border: 1px solid var(--border-strong);
      font-size: 0.7rem;
      font-weight: 600;
      color: var(--ink);
      background: var(--bg);
    }}

    .sidebar-actions {{
      display: flex;
      gap: 0.45rem;
      margin-bottom: 0.65rem;
    }}
    .sidebar-actions .icon-btn {{ flex: 1; justify-content: center; font-size: 0.75rem; }}

    #toc-filter {{
      width: 100%;
      padding: 0.4rem 0.6rem;
      border: 1px solid var(--border-strong);
      border-radius: 6px;
      background: var(--bg);
      color: var(--ink);
      font-family: var(--font-sans);
      font-size: 0.78rem;
    }}
    #toc-filter:focus {{
      outline: 2px solid var(--heading);
      outline-offset: 1px;
    }}

    .toc-scroll {{
      flex: 1;
      overflow-y: auto;
      padding: 0.7rem 0.75rem 2rem;
    }}

    .toc-group {{ margin-bottom: 0.55rem; }}

    .toc-h2 {{
      display: block;
      padding: 0.24rem 0.45rem;
      border-radius: 5px;
      font-size: 0.8rem;
      font-weight: 600;
      line-height: 1.35;
      color: var(--ink);
      text-decoration: none;
    }}
    .toc-h2:hover {{ background: var(--bg-hover); }}

    .toc-sub {{
      list-style: none;
      margin: 0.12rem 0 0;
      padding: 0 0 0 0.75rem;
    }}

    .toc-h3 {{
      display: block;
      padding: 0.18rem 0.45rem;
      border-radius: 4px;
      font-size: 0.755rem;
      line-height: 1.35;
      color: var(--ink-muted);
      text-decoration: none;
    }}
    .toc-h3:hover {{ background: var(--bg-hover); color: var(--ink); }}

    .toc-h2.active, .toc-h3.active {{
      color: var(--heading);
      background: var(--bg-hover);
      font-weight: 600;
    }}

    .drawer-backdrop {{
      display: none;
      position: fixed;
      inset: 0;
      background: rgba(0, 0, 0, 0.42);
      z-index: 140;
    }}

    /* Main reading column */
    .main {{
      margin-left: var(--sidebar-w);
      flex: 1;
      min-width: 0;
      padding: 2.5rem 2.2rem 5rem;
    }}

    .book-container {{
      max-width: var(--content-max);
      margin: 0 auto;
    }}

    /* Book masthead */
    .masthead {{
      padding-bottom: 1.8rem;
      margin-bottom: 2.4rem;
      border-bottom: 1px solid var(--border-strong);
    }}

    .masthead-kicker {{
      font-family: var(--font-sans);
      font-size: 0.78rem;
      font-weight: 600;
      letter-spacing: 0.04em;
      text-transform: uppercase;
      color: var(--heading);
      margin-bottom: 0.55rem;
    }}

    .masthead h1 {{
      margin: 0 0 0.75rem;
      font-family: var(--font-serif);
      font-size: clamp(1.9rem, 3.6vw, 2.55rem);
      font-weight: 600;
      line-height: 1.15;
      letter-spacing: -0.015em;
      color: var(--ink);
    }}

    .masthead-byline {{
      font-family: var(--font-sans);
      font-size: 0.88rem;
      color: var(--ink-muted);
      margin: 0 0 1.15rem;
      line-height: 1.5;
    }}

    .masthead-links {{
      display: flex;
      flex-wrap: wrap;
      gap: 0.65rem;
      margin-bottom: 0.9rem;
    }}

    .btn-primary {{
      display: inline-flex;
      align-items: center;
      gap: 0.4rem;
      padding: 0.52rem 0.95rem;
      border-radius: 6px;
      background: var(--heading);
      color: #ffffff;
      font-family: var(--font-sans);
      font-size: 0.84rem;
      font-weight: 600;
      text-decoration: none;
    }}
    .btn-primary:hover {{ filter: brightness(1.08); }}

    .btn-secondary {{
      display: inline-flex;
      align-items: center;
      gap: 0.4rem;
      padding: 0.52rem 0.95rem;
      border-radius: 6px;
      border: 1px solid var(--border-strong);
      background: var(--bg-sidebar);
      color: var(--ink);
      font-family: var(--font-sans);
      font-size: 0.84rem;
      font-weight: 500;
      text-decoration: none;
    }}
    .btn-secondary:hover {{ background: var(--bg-hover); }}

    .masthead-license {{
      font-family: var(--font-sans);
      font-size: 0.76rem;
      color: var(--ink-faint);
      margin: 0;
    }}

    /* Monograph body typography */
    article.monograph h2 {{
      margin: 3.1rem 0 1rem;
      padding-top: 1.2rem;
      border-top: 1px solid var(--border);
      font-family: var(--font-serif);
      font-size: 1.62rem;
      font-weight: 700;
      line-height: 1.24;
      color: var(--heading);
    }}
    article.monograph > h2:first-child {{
      margin-top: 0;
      padding-top: 0;
      border-top: none;
    }}

    article.monograph h3 {{
      margin: 2.15rem 0 0.7rem;
      font-family: var(--font-serif);
      font-size: 1.25rem;
      font-weight: 700;
      line-height: 1.3;
      color: var(--heading);
    }}

    .heading-anchor {{
      margin-left: 0.42rem;
      font-family: var(--font-sans);
      font-size: 0.78em;
      font-weight: 400;
      color: var(--ink-faint);
      text-decoration: none;
      opacity: 0;
      transition: opacity 120ms ease;
    }}
    h2:hover .heading-anchor,
    h3:hover .heading-anchor,
    .heading-anchor:focus {{
      opacity: 1;
    }}

    article.monograph p {{
      margin: 0 0 1.05rem;
      hyphens: auto;
    }}

    article.monograph a {{
      color: var(--link);
      text-decoration: underline;
      text-decoration-thickness: 1px;
      text-underline-offset: 2px;
    }}
    article.monograph a:hover {{ color: var(--accent); }}

    article.monograph ul, article.monograph ol {{
      margin: 0.5rem 0 1.15rem;
      padding-left: 1.45rem;
    }}
    article.monograph li {{ margin-bottom: 0.4rem; }}

    /* Inline code */
    article.monograph code {{
      font-family: var(--font-mono);
      font-size: 0.81em;
      background: var(--bg-code);
      border: 1px solid var(--border);
      border-radius: 3px;
      padding: 0.08em 0.3em;
    }}

    /* Code blocks */
    .mem-code {{
      margin: 1.15rem 0;
      border: 1px solid var(--border-strong);
      border-radius: 7px;
      overflow: hidden;
      background: var(--bg-code);
      box-shadow: var(--shadow);
    }}

    .code-bar {{
      display: flex;
      align-items: center;
      justify-content: space-between;
      padding: 0.28rem 0.65rem;
      background: var(--bg-code-bar);
      border-bottom: 1px solid var(--border);
      font-family: var(--font-sans);
      font-size: 0.7rem;
      color: var(--ink-muted);
    }}

    .code-lang {{
      text-transform: uppercase;
      letter-spacing: 0.05em;
      font-weight: 600;
    }}

    .copy-btn {{
      border: 1px solid var(--border-strong);
      background: var(--bg);
      color: var(--ink);
      border-radius: 4px;
      padding: 0.14rem 0.48rem;
      font-family: var(--font-sans);
      font-size: 0.7rem;
      cursor: pointer;
    }}
    .copy-btn:hover {{ background: var(--bg-hover); }}

    .mem-code pre {{
      margin: 0;
      padding: 0.85rem 1rem;
      overflow-x: auto;
      line-height: 1.48;
      background: transparent;
    }}

    .mem-code pre code {{
      font-family: var(--font-mono);
      font-size: 0.82rem;
      background: transparent;
      border: none;
      padding: 0;
      color: var(--ink);
    }}

    /* Figures, SVG diagrams, and captions */
    article.monograph figure {{
      margin: 1.75rem 0;
      padding: 0;
    }}

    .fig-canvas {{
      display: flex;
      justify-content: center;
      padding: 1rem 0.85rem;
      background: var(--fig-surface);
      border: 1px solid var(--border);
      border-radius: 7px;
      box-shadow: var(--shadow);
      overflow-x: auto;
    }}

    .mem-svg {{
      display: block;
      height: auto;
      width: 100%;
    }}

    article.monograph figcaption {{
      margin-top: 0.6rem;
      font-family: var(--font-serif);
      font-size: 0.9rem;
      line-height: 1.48;
      color: var(--ink-muted);
      text-align: center;
      padding: 0 0.5rem;
    }}

    /* Responsive tables */
    .table-wrap {{
      overflow-x: auto;
      -webkit-overflow-scrolling: touch;
      border-top: 1.5px solid var(--ink);
      border-bottom: 1.5px solid var(--ink);
      margin: 0.25rem 0;
    }}

    article.monograph table {{
      width: 100%;
      border-collapse: collapse;
      font-family: var(--font-sans);
      font-size: 0.84rem;
      line-height: 1.42;
      font-variant-numeric: tabular-nums;
    }}

    article.monograph th {{
      text-align: left;
      font-weight: 600;
      padding: 0.52rem 0.65rem;
      border-bottom: 1px solid var(--border-strong);
      background: var(--bg-sidebar);
      color: var(--ink);
    }}

    article.monograph td {{
      padding: 0.45rem 0.65rem;
      border-bottom: 1px solid var(--border);
      vertical-align: top;
    }}

    article.monograph tbody tr:last-child td {{ border-bottom: none; }}
    article.monograph table code {{ font-size: 0.85em; }}

    /* MathML display equations */
    math[display="block"] {{
      display: block;
      margin: 1.15rem auto;
      padding: 0.4rem 0;
      overflow-x: auto;
      font-size: 1.04em;
    }}

    /* Footnotes & References */
    sup[role="doc-noteref"] a {{
      text-decoration: none;
      font-family: var(--font-sans);
      font-size: 0.72em;
      font-weight: 600;
      padding: 0 0.14em;
    }}

    section[role="doc-bibliography"] ul,
    section[role="doc-endnotes"] ol {{
      padding-left: 0;
      list-style: none;
      font-size: 0.88rem;
      line-height: 1.55;
      color: var(--ink-muted);
    }}

    section[role="doc-bibliography"] li,
    section[role="doc-endnotes"] li {{
      padding: 0.32rem 0.5rem;
      border-radius: 5px;
      margin-bottom: 0.25rem;
      overflow-wrap: anywhere;
    }}

    section[role="doc-bibliography"] li:target,
    section[role="doc-endnotes"] li:target {{
      background: var(--bg-hover);
      color: var(--ink);
      outline: 1px solid var(--heading);
    }}

    section[role="doc-bibliography"] .prefix {{
      font-family: var(--font-sans);
      font-weight: 600;
      margin-right: 0.35rem;
    }}

    section[role="doc-endnotes"] sup[role="doc-backlink"] {{
      font-family: var(--font-sans);
      font-weight: 600;
      margin-right: 0.45rem;
    }}

    /* Inline footnote preview popover */
    #fn-popover {{
      display: none;
      position: fixed;
      bottom: 1.25rem;
      right: 1.25rem;
      max-width: min(460px, calc(100vw - 2rem));
      background: var(--bg-sidebar);
      color: var(--ink);
      border: 1px solid var(--border-strong);
      border-left: 3px solid var(--heading);
      border-radius: 7px;
      padding: 0.8rem 1rem;
      box-shadow: 0 8px 28px rgba(0, 0, 0, 0.18);
      z-index: 250;
      font-family: var(--font-serif);
      font-size: 0.9rem;
      line-height: 1.48;
    }}
    #fn-popover .fn-pop-head {{
      display: flex;
      justify-content: space-between;
      align-items: center;
      font-family: var(--font-sans);
      font-size: 0.74rem;
      font-weight: 600;
      color: var(--heading);
      margin-bottom: 0.35rem;
    }}
    #fn-popover button {{
      border: none;
      background: transparent;
      color: var(--ink-muted);
      cursor: pointer;
      font-size: 1rem;
      line-height: 1;
      padding: 0 0.2rem;
    }}

    footer.colophon {{
      margin-top: 3.5rem;
      padding-top: 1.4rem;
      border-top: 1px solid var(--border-strong);
      font-family: var(--font-sans);
      font-size: 0.8rem;
      color: var(--ink-muted);
      display: flex;
      flex-wrap: wrap;
      justify-content: space-between;
      gap: 0.75rem;
    }}

    /* Responsive mobile/tablet layout */
    @media (max-width: 1040px) {{
      .mobile-bar {{ display: flex; }}
      .sidebar {{
        transform: translateX(-100%);
        transition: transform 200ms ease;
        box-shadow: 4px 0 24px rgba(0, 0, 0, 0.2);
      }}
      .sidebar.open {{ transform: translateX(0); }}
      .drawer-backdrop.open {{ display: block; }}
      .main {{
        margin-left: 0;
        padding: 1.5rem 1.15rem 4rem;
      }}
      body {{ font-size: 17px; }}
    }}

    @media print {{
      .sidebar, .mobile-bar, #read-progress, .copy-btn, #fn-popover {{ display: none !important; }}
      .main {{ margin-left: 0; padding: 0; }}
    }}
  </style>
  <script>
    (function () {{
      var saved = localStorage.getItem("mem2026-theme");
      var dark = saved ? saved === "dark" : window.matchMedia("(prefers-color-scheme: dark)").matches;
      if (dark) document.documentElement.setAttribute("data-theme", "dark");
    }})();
  </script>
</head>
<body>
  <div id="read-progress" aria-hidden="true"></div>

  <header class="mobile-bar">
    <button type="button" class="icon-btn" id="menu-open" aria-label="Open table of contents">Contents</button>
    <a class="mobile-title" href="#top">Memory in 2026</a>
    <div style="display:flex;gap:0.4rem;">
      <a class="icon-btn" href="./{pdf_filename}">PDF</a>
      <button type="button" class="icon-btn theme-toggle" aria-label="Toggle color theme">Theme</button>
    </div>
  </header>

  <div class="drawer-backdrop" id="drawer-backdrop"></div>

  <div class="layout">
    <aside class="sidebar" id="sidebar" aria-label="Table of Contents">
      <div class="sidebar-head">
        <a class="sidebar-brand" href="#top">{title}</a>
        <div class="sidebar-meta">
          <span>{author} · {date}</span>
          <span class="badge">{version}</span>
        </div>
        <div class="sidebar-actions">
          <a class="icon-btn" href="./{pdf_filename}">PDF (70 pp.)</a>
          <a class="icon-btn" href="{repo_url}" target="_blank" rel="noopener">GitHub</a>
          <button type="button" class="icon-btn theme-toggle" aria-label="Toggle color theme">Theme</button>
        </div>
        <input type="search" id="toc-filter" placeholder="Filter chapters &amp; sections..." aria-label="Filter table of contents">
      </div>
      <nav class="toc-scroll" id="toc">
{toc_html}
      </nav>
    </aside>

    <main class="main" id="top">
      <div class="book-container">
        <header class="masthead">
          <div class="masthead-kicker">Online Edition · {version}</div>
          <h1>{title}</h1>
          <p class="masthead-byline">
            {author} · {date} · 12 Chapters + 2 Appendices · 42,161 Words · 122 Figures, Tables &amp; Listings
          </p>
          <div class="masthead-links">
            <a class="btn-primary" href="./{pdf_filename}">Download PDF ({version}, 70 pp.)</a>
            <a class="btn-secondary" href="{repo_url}" target="_blank" rel="noopener">Source, Benchmarks &amp; CSVs on GitHub</a>
            <a class="btn-secondary" href="{release_url}" target="_blank" rel="noopener">Release {release_tag}</a>
          </div>
          <p class="masthead-license">
            Copyright © 2026 {author} · Prose &amp; figures: CC BY-SA 4.0 · Code &amp; benchmarks: MIT · Generated directly from the Typst monograph source.
          </p>
        </header>

        <article class="monograph">
{body_html}
        </article>

        <footer class="colophon">
          <span>{title} ({version}) · {author}</span>
          <span><a href="./{pdf_filename}">PDF Edition</a> · <a href="{repo_url}" target="_blank" rel="noopener">GitHub</a> · <a href="#top">Back to top</a></span>
        </footer>
      </div>
    </main>
  </div>

  <div id="fn-popover" role="dialog" aria-live="polite">
    <div class="fn-pop-head">
      <span id="fn-pop-title">Note</span>
      <button type="button" id="fn-pop-close" aria-label="Close note">×</button>
    </div>
    <div id="fn-pop-body"></div>
  </div>

  <script>
    (function () {{
      // Theme toggle
      function applyTheme(dark) {{
        if (dark) document.documentElement.setAttribute("data-theme", "dark");
        else document.documentElement.removeAttribute("data-theme");
        localStorage.setItem("mem2026-theme", dark ? "dark" : "light");
        document.querySelectorAll(".theme-toggle").forEach(function (btn) {{
          btn.textContent = dark ? "Light" : "Dark";
        }});
      }}
      applyTheme(document.documentElement.getAttribute("data-theme") === "dark");
      document.querySelectorAll(".theme-toggle").forEach(function (btn) {{
        btn.addEventListener("click", function () {{
          applyTheme(document.documentElement.getAttribute("data-theme") !== "dark");
        }});
      }});

      // Mobile drawer
      var sidebar = document.getElementById("sidebar");
      var backdrop = document.getElementById("drawer-backdrop");
      var menuOpen = document.getElementById("menu-open");
      function closeDrawer() {{
        sidebar.classList.remove("open");
        backdrop.classList.remove("open");
      }}
      if (menuOpen) {{
        menuOpen.addEventListener("click", function () {{
          sidebar.classList.add("open");
          backdrop.classList.add("open");
        }});
      }}
      backdrop.addEventListener("click", closeDrawer);
      document.querySelectorAll("#toc a").forEach(function (a) {{
        a.addEventListener("click", closeDrawer);
      }});

      // TOC filter
      var filterInput = document.getElementById("toc-filter");
      filterInput.addEventListener("input", function () {{
        var q = filterInput.value.trim().toLowerCase();
        document.querySelectorAll(".toc-group").forEach(function (group) {{
          var h2 = group.querySelector(".toc-h2");
          var h2Match = !q || (h2 && h2.textContent.toLowerCase().includes(q));
          var anySub = false;
          group.querySelectorAll("li").forEach(function (li) {{
            var m = h2Match || li.textContent.toLowerCase().includes(q);
            li.style.display = m ? "" : "none";
            if (m) anySub = true;
          }});
          group.style.display = (h2Match || anySub) ? "" : "none";
        }});
      }});

      // Active section tracking
      var headings = Array.from(document.querySelectorAll("article.monograph h2[id], article.monograph h3[id]"));
      var tocLinks = new Map();
      document.querySelectorAll("#toc a[data-toc-id]").forEach(function (a) {{
        tocLinks.set(a.getAttribute("data-toc-id"), a);
      }});
      var activeId = null;
      if ("IntersectionObserver" in window && headings.length) {{
        var observer = new IntersectionObserver(function (entries) {{
          entries.forEach(function (e) {{
            if (e.isIntersecting) {{
              if (activeId && tocLinks.has(activeId)) tocLinks.get(activeId).classList.remove("active");
              activeId = e.target.id;
              if (tocLinks.has(activeId)) {{
                var el = tocLinks.get(activeId);
                el.classList.add("active");
              }}
            }}
          }});
        }}, {{ rootMargin: "0px 0px -78% 0px", threshold: 0 }});
        headings.forEach(function (h) {{ observer.observe(h); }});
      }}

      // Reading progress bar
      var progress = document.getElementById("read-progress");
      window.addEventListener("scroll", function () {{
        var max = document.documentElement.scrollHeight - window.innerHeight;
        var pct = max > 0 ? Math.min(100, Math.max(0, (window.scrollY / max) * 100)) : 0;
        progress.style.width = pct.toFixed(2) + "%";
      }}, {{ passive: true }});

      // Code copy buttons
      document.querySelectorAll(".mem-code .copy-btn").forEach(function (btn) {{
        btn.addEventListener("click", function () {{
          var code = btn.closest(".mem-code").querySelector("pre code");
          if (!code) return;
          navigator.clipboard.writeText(code.textContent).then(function () {{
            btn.textContent = "Copied";
            setTimeout(function () {{ btn.textContent = "Copy"; }}, 1400);
          }});
        }});
      }});

      // Inline footnote & citation preview popover on click (Shift/Ctrl/Meta-click jumps directly)
      var pop = document.getElementById("fn-popover");
      var popTitle = document.getElementById("fn-pop-title");
      var popBody = document.getElementById("fn-pop-body");
      document.getElementById("fn-pop-close").addEventListener("click", function () {{
        pop.style.display = "none";
      }});
      popBody.addEventListener("click", function (e) {{
        var link = e.target.closest("a[href^='#']");
        if (link) pop.style.display = "none";
      }});
      document.addEventListener("keydown", function (e) {{
        if (e.key === "Escape") pop.style.display = "none";
      }});
      document.querySelectorAll('sup[role="doc-noteref"] a, a[role="doc-biblioref"]').forEach(function (a) {{
        a.addEventListener("click", function (e) {{
          if (e.metaKey || e.ctrlKey || e.shiftKey) return;
          var href = a.getAttribute("href");
          if (!href || !href.startsWith("#")) return;
          var target = document.getElementById(href.slice(1));
          if (!target) return;
          e.preventDefault();
          var clone = target.cloneNode(true);
          var back = clone.querySelector('[role="doc-backlink"]');
          if (back) back.remove();
          popTitle.textContent = a.getAttribute("role") === "doc-biblioref" ? "Reference " + a.textContent : "Footnote " + a.textContent;
          popBody.innerHTML = clone.innerHTML + ' <a href="' + href + '" style="font-family:var(--font-sans);font-size:0.78rem;margin-left:0.35rem;">Jump ↓</a>';
          pop.style.display = "block";
        }});
      }});
    }})();
  </script>
</body>
</html>
"""


def main() -> None:
    repo = Path(__file__).resolve().parent.parent
    ap = argparse.ArgumentParser(description="Build the GitHub Pages HTML web edition.")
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
    typst_css, body = extract_parts(raw_html)
    body, svg_count = externalize_svgs(body, args.out_dir / "figures")
    body, toc_items = enhance_body(body)
    toc_html = render_toc(toc_items)

    description = (
        "An empirical 2026 systems monograph covering DRAM, CPU caches, virtual memory, "
        "frontends, multicore coherence, OS/storage, GPUs, compilers, performance tools, and CXL."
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
        toc_html=toc_html,
        body_html=body,
    )

    args.out_dir.mkdir(parents=True, exist_ok=True)
    index_path = args.out_dir / "index.html"
    index_path.write_text(page, encoding="utf-8")
    (args.out_dir / ".nojekyll").write_text("", encoding="utf-8")

    print(
        f"Built {index_path} ({len(page):,} bytes), "
        f"{svg_count} external SVG figures in {args.out_dir / 'figures'}, "
        f"{len(toc_items)} TOC entries."
    )


if __name__ == "__main__":
    main()
