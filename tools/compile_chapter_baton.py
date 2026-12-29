#!/usr/bin/env python3
"""Compile a bounded Chapter Baton Packet for authoring long-form textbooks.

Keeps chapter-author context O(1) (~6k-10k tokens) regardless of total book length by
deterministically assembling:
1. Book metadata, dual-license notice, and editorial principles (`outline.yaml`).
2. Target chapter contract, 0-to-100 ramp, and section plan (`outline.yaml`).
3. Live Cross-Chapter Narrative Baton (`state/reader-baton.md`).
4. Founding Voice Exemplar excerpt from Chapter 1 (`chapters/<ch1>.typ`, figures stripped).
5. Verbatim trailing ~600 prose words of Chapter N-1 (`chapters/<prev>.typ`, figures stripped).
6. Harvested open-licensed (`adapt_prose`) and clean-room (`facts_only`) briefs (`sources/<slug>.yaml`).
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path
from typing import Any

import yaml


def strip_typst_figures_and_imports(src: str) -> str:
    """Remove `#import` blocks and `#figure(...) <label>` blocks to leave readable prose."""
    lines: list[str] = []
    in_import_parens = 0
    for ln in src.splitlines():
        stripped = ln.lstrip()
        if in_import_parens > 0:
            in_import_parens += ln.count("(") - ln.count(")")
            continue
        if stripped.startswith("#import "):
            delta = ln.count("(") - ln.count(")")
            if delta > 0:
                in_import_parens = delta
            continue
        lines.append(ln)
    text = "\n".join(lines)

    out: list[str] = []
    i = 0
    n = len(text)
    needle = "#figure("
    while i < n:
        pos = text.find(needle, i)
        if pos == -1:
            out.append(text[i:])
            break
        out.append(text[i:pos])
        depth = 0
        j = pos + len("#figure")
        while j < n:
            ch = text[j]
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                if depth == 0:
                    j += 1
                    break
            j += 1
        # Also consume optional `<fig-label>` right after closing `)`
        m = re.match(r"[ \t]*<[A-Za-z0-9_-]+>[ \t]*\n?", text[j:])
        if m:
            j += m.end()
        i = j
    cleaned = "".join(out)
    return re.sub(r"\n{3,}", "\n\n", cleaned).strip()


def take_first_words(text: str, limit: int) -> str:
    words = text.split()
    if len(words) <= limit:
        return text.strip()
    # Snap cleanly to paragraph or sentence boundary near `limit`
    paragraphs = [p.strip() for p in text.split("\n\n") if p.strip()]
    acc: list[str] = []
    count = 0
    for p in paragraphs:
        pw = len(p.split())
        if count > 0 and count + pw > int(limit * 1.18):
            break
        acc.append(p)
        count += pw
        if count >= limit:
            break
    if acc:
        return "\n\n".join(acc)
    return " ".join(words[:limit]) + " ..."


def take_trailing_words(text: str, limit: int) -> str:
    words = text.split()
    if len(words) <= limit:
        return text.strip()
    paragraphs = [p.strip() for p in text.split("\n\n") if p.strip()]
    acc: list[str] = []
    count = 0
    for p in reversed(paragraphs):
        pw = len(p.split())
        if count > 0 and count + pw > int(limit * 1.22):
            break
        acc.append(p)
        count += pw
        if count >= limit:
            break
    if acc:
        return "\n\n".join(reversed(acc))
    return "... " + " ".join(words[-limit:])


def resolve_chapter(chapters: list[dict[str, Any]], query: str) -> tuple[int, dict[str, Any]]:
    q = query.strip()
    for idx, ch in enumerate(chapters):
        slug = str(ch.get("slug", ""))
        num = str(ch.get("number", ""))
        if q == slug or q == num or slug.startswith(f"{q}-") or (q.isdigit() and int(q) == int(num)):
            return idx, ch
    available = ", ".join(str(c.get("slug")) for c in chapters)
    raise ValueError(f"Chapter '{query}' not found in outline.yaml (available: {available})")


def format_sources_section(manifest_path: Path) -> str:
    if not manifest_path.is_file():
        return (
            f"> **Sources not yet harvested:** `{manifest_path}` does not exist yet.\n"
            f"> Run the `textbook-harvester` skill to populate `{manifest_path}` and pass "
            f"`python3 tools/validate_sources.py` before drafting chapter prose."
        )

    data = yaml.safe_load(manifest_path.read_text(encoding="utf-8")) or {}
    sources = data.get("sources", [])
    adapt = [s for s in sources if s.get("mode") == "adapt_prose"]
    facts = [s for s in sources if s.get("mode") == "facts_only"]

    lines: list[str] = []
    if adapt:
        lines.append("### Open-licensed human explanations (`adapt_prose` — unify into book voice, auto-credited)")
        lines.append("")
        for s in adapt:
            secs = ", ".join(str(x) for x in s.get("sections_informed", []))
            lines.append(f"- **`{s.get('id')}`** — *{s.get('title')}* ({s.get('authors')}, {s.get('year')}) [`{s.get('license')}`]")
            lines.append(f"  - Sections informed: {secs}")
            for ins in s.get("explanatory_insights", []):
                lines.append(f"  - {ins}")
        lines.append("")

    if facts:
        lines.append("### Clean-room factual briefs (`facts_only` — unprotected mechanisms only; write original prose & examples)")
        lines.append("")
        for s in facts:
            secs = ", ".join(str(x) for x in s.get("sections_informed", []))
            lines.append(f"- **`{s.get('id')}`** — *{s.get('title')}* ({s.get('authors')}, {s.get('year')}) [`{s.get('license')}`]")
            lines.append(f"  - Sections informed: {secs}")
            for ins in s.get("explanatory_insights", []):
                lines.append(f"  - {ins}")
        lines.append("")

    return "\n".join(lines).strip()


def build_packet(
    book_dir: Path,
    chapter_query: str,
    trailing_words: int,
    exemplar_words: int,
) -> tuple[str, dict[str, Any]]:
    outline_path = book_dir / "outline.yaml"
    if not outline_path.is_file():
        raise FileNotFoundError(f"Missing {outline_path}")

    outline = yaml.safe_load(outline_path.read_text(encoding="utf-8"))
    book = outline["book"]
    chapters = outline["chapters"]
    ch_idx, ch = resolve_chapter(chapters, chapter_query)

    baton_path = book_dir / "state" / "reader-baton.md"
    baton_text = (
        baton_path.read_text(encoding="utf-8").strip()
        if baton_path.is_file()
        else "_No `state/reader-baton.md` initialized yet (Chapter 1 bootstrap)._"
    )
    baton_words = len(baton_text.split())

    # Voice exemplar from Chapter 1 (if authoring Chapter 2+)
    exemplar_block = ""
    if ch_idx > 0:
        ch1_path = book_dir / str(chapters[0]["file"])
        if ch1_path.is_file():
            ch1_clean = strip_typst_figures_and_imports(ch1_path.read_text(encoding="utf-8"))
            exemplar_block = take_first_words(ch1_clean, exemplar_words)

    # Trailing ~600 words from immediately preceding chapter (Chapter N-1)
    prev_block = ""
    prev_title = ""
    if ch_idx > 0:
        prev_ch = chapters[ch_idx - 1]
        prev_title = f"Chapter {prev_ch.get('number')}: {prev_ch.get('title')} (`{prev_ch.get('file')}`)"
        prev_path = book_dir / str(prev_ch["file"])
        if prev_path.is_file():
            prev_clean = strip_typst_figures_and_imports(prev_path.read_text(encoding="utf-8"))
            prev_block = take_trailing_words(prev_clean, trailing_words)
        else:
            prev_block = f"_Preceding chapter file `{prev_path}` has not been drafted yet._"

    manifest_path = book_dir / str(ch.get("sources_file", f"sources/{ch['slug']}.yaml"))
    sources_md = format_sources_section(manifest_path)

    target_words = int(ch.get("target_words", 3000))
    mega_note = ""
    if target_words > 5500:
        arcs = max(2, round(target_words / 4000))
        mega_note = (
            f"\n> **Mega-chapter execution note (`target_words: {target_words}`):** "
            f"Author this chapter in {arcs} sequential ~3,500-4,500-word continuous arcs rather than "
            f"500-word fragments, passing a short intra-chapter sub-baton and reading the trailing "
            f"~500 words of the prior arc at each seam.\n"
        )

    sections_md = []
    for sec in ch.get("sections", []):
        sections_md.append(f"- **{sec.get('id')} {sec.get('title')}** — {sec.get('summary')}")

    ramp = ch.get("ramp_0_to_100", {})
    ramp_md = "\n".join(f"- **{k}:** {v}" for k, v in ramp.items())

    principles_md = "\n".join(f"- {p}" for p in book.get("editorial_principles", []))
    prose_lic = book.get("licenses", {}).get("prose_and_figures", {}).get("label", "CC BY-SA 4.0")
    code_lic = book.get("licenses", {}).get("code_and_scripts", {}).get("label", "MIT")

    parts: list[str] = [
        f"# Chapter Baton Packet · Chapter {ch.get('number')}: {ch.get('title')} (`{ch.get('slug')}`)",
        "",
        "## 1. Book identity & editorial principles",
        f"- **Title:** {book.get('title')}",
        f"- **Author:** {book.get('author')}",
        f"- **Licenses:** Prose & figures `{prose_lic}` · Code & scripts `{code_lic}`",
        "",
        "### Editorial principles",
        principles_md,
        "",
        f"## 2. Target chapter contract (`{ch.get('file')}`)",
        f"- **Chapter:** {ch.get('number')} — {ch.get('title')}",
        f"- **Target word budget:** ~{target_words} prose words ({ch.get('share_of_book', 'n/a')} of book)",
        f"- **Reader goal:** {ch.get('reader_goal')}",
        f"- **Reader skip guidance:** {ch.get('skip_guidance')}",
        mega_note.rstrip(),
        "### Internal 0-to-100 ramp",
        ramp_md,
        "",
        "### Planned sections (sentence-case headings)",
        "\n".join(sections_md),
        "",
        "## 3. Cross-Chapter Narrative Baton (`state/reader-baton.md`)",
        baton_text,
    ]

    if exemplar_block:
        parts.extend([
            "",
            "## 4. Founding Voice Exemplar (opening of Chapter 1)",
            "Match this calm, candid human whiteboard register:",
            "",
            "```typst",
            exemplar_block,
            "```",
        ])

    if prev_block:
        parts.extend([
            "",
            f"## 5. Immediate narrative seam (trailing ~{trailing_words} words of {prev_title})",
            "Pick up directly from this closing bridge without repeating what was just explained:",
            "",
            "```typst",
            prev_block,
            "```",
        ])

    parts.extend([
        "",
        f"## 6. Chapter source manifest (`{ch.get('sources_file')}`)",
        sources_md,
        "",
    ])

    packet_md = "\n".join(p for p in parts if p is not None)
    total_words = len(packet_md.split())
    approx_tokens = int(round(total_words * 1.33))

    stats = {
        "slug": ch.get("slug"),
        "chapter_number": ch.get("number"),
        "packet_words": total_words,
        "approx_tokens": approx_tokens,
        "baton_words": baton_words,
        "sources_ready": manifest_path.is_file(),
    }
    header_badge = (
        f"<!-- Baton packet budget: {total_words} words (~{approx_tokens} tokens) | "
        f"reader-baton: {baton_words} words | sources_ready: {manifest_path.is_file()} -->\n"
    )
    return header_badge + packet_md, stats


def main() -> int:
    parser = argparse.ArgumentParser(description="Compile a bounded Chapter Baton Packet.")
    parser.add_argument("chapter", help="Target chapter slug or number (e.g., 03-core-concepts or 3)")
    parser.add_argument("--book-dir", default="book", help="Path to book directory (default: book)")
    parser.add_argument("--out", default=None, help="Write Markdown packet to file instead of stdout")
    parser.add_argument("--trailing-words", type=int, default=600, help="Trailing words from Chapter N-1 (default: 600)")
    parser.add_argument("--exemplar-words", type=int, default=500, help="Voice exemplar words from Chapter 1 (default: 500)")
    args = parser.parse_args()

    try:
        packet_md, stats = build_packet(
            Path(args.book_dir),
            args.chapter,
            trailing_words=args.trailing_words,
            exemplar_words=args.exemplar_words,
        )
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    if args.out:
        out_path = Path(args.out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(packet_md, encoding="utf-8")
        budget_note = "OK (bounded O(1) author context)" if stats["approx_tokens"] <= 11000 else "WARN (exceeds 11k token budget; compact reader-baton.md)"
        print(
            f"Compiled baton packet for '{stats['slug']}' -> {out_path} "
            f"({stats['packet_words']} words, ~{stats['approx_tokens']} tokens; {budget_note}; "
            f"sources_ready={stats['sources_ready']})."
        )
    else:
        sys.stdout.write(packet_md)

    if stats["baton_words"] > 1800:
        print(
            f"WARNING: state/reader-baton.md is {stats['baton_words']} words (>1,800); "
            f"fold older unpacked simplifications into the earned mental model summary.",
            file=sys.stderr,
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
