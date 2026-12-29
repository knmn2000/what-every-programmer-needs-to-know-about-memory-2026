#!/usr/bin/env python3
"""Validate textbook outline and per-chapter source manifests for license compliance.

Domain-agnostic validator for multi-agent textbook / monograph repositories.
Checks:
1. `outline.yaml` schema, chapter metadata, and presence of files for drafted chapters.
2. `sources/*.yaml` schema, unique source IDs, and valid modes (`adapt_prose` | `facts_only`).
3. SPDX license compatibility between `book.licenses.prose_and_figures.spdx` and every
   `adapt_prose` entry, plus required `license_verified_at` and `attribution_text`.
4. Clean-room invariants on `facts_only` entries (no `attribution_text` claiming adapted
   prose, explicit clean-room/factual framing, and no multi-word verbatim quotes).
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path
from typing import Any

import yaml

# Canonical SPDX normalization map for common human-written license strings.
LICENSE_ALIASES: dict[str, str] = {
    "cc0": "CC0-1.0",
    "cc0 1.0": "CC0-1.0",
    "cc0-1.0": "CC0-1.0",
    "public domain": "CC-PDDC",
    "cc-pddc": "CC-PDDC",
    "mit": "MIT",
    "mit license": "MIT",
    "bsd-2-clause": "BSD-2-Clause",
    "2-clause bsd": "BSD-2-Clause",
    "freebsd-doc": "BSD-2-Clause",
    "bsd-3-clause": "BSD-3-Clause",
    "3-clause bsd": "BSD-3-Clause",
    "isc": "ISC",
    "apache-2.0": "Apache-2.0",
    "apache 2.0": "Apache-2.0",
    "cc by 3.0": "CC-BY-3.0",
    "cc-by-3.0": "CC-BY-3.0",
    "cc by 4.0": "CC-BY-4.0",
    "cc-by-4.0": "CC-BY-4.0",
    "cc by-sa 3.0": "CC-BY-SA-3.0",
    "cc-by-sa-3.0": "CC-BY-SA-3.0",
    "cc by-sa 4.0": "CC-BY-SA-4.0",
    "cc-by-sa-4.0": "CC-BY-SA-4.0",
}

PERMISSIVE_PROSE_LICENSES = {
    "CC0-1.0",
    "CC-PDDC",
    "MIT",
    "BSD-2-Clause",
    "BSD-3-Clause",
    "ISC",
    "Apache-2.0",
}

ATTRIBUTION_PROSE_LICENSES = PERMISSIVE_PROSE_LICENSES | {
    "CC-BY-3.0",
    "CC-BY-4.0",
}

# Allowed upstream `adapt_prose` licenses keyed by the book's prose SPDX license.
COMPATIBLE_ADAPT_PROSE: dict[str, set[str]] = {
    "CC-BY-SA-4.0": ATTRIBUTION_PROSE_LICENSES | {"CC-BY-SA-3.0", "CC-BY-SA-4.0"},
    "CC-BY-4.0": ATTRIBUTION_PROSE_LICENSES,
    "MIT": PERMISSIVE_PROSE_LICENSES,
    "Apache-2.0": PERMISSIVE_PROSE_LICENSES,
    "BSD-2-Clause": PERMISSIVE_PROSE_LICENSES,
    "BSD-3-Clause": PERMISSIVE_PROSE_LICENSES,
    "CC0-1.0": {"CC0-1.0", "CC-PDDC"},
}

PLACEHOLDER_RE = re.compile(r"^(todo|tbd|unknown|unverified|assumed|n/?a|none)$", re.I)
LONG_QUOTE_RE = re.compile(r'["\u201c]([^"\u201d]{25,})["\u201d]')


def normalize_spdx(raw: str) -> str:
    key = raw.strip().lower()
    return LICENSE_ALIASES.get(key, raw.strip())


def load_yaml(path: Path, errors: list[str]) -> Any:
    try:
        with path.open("r", encoding="utf-8") as fh:
            return yaml.safe_load(fh)
    except Exception as exc:
        errors.append(f"{path}: failed to parse YAML ({exc})")
        return None


def validate_outline(book_dir: Path, errors: list[str]) -> tuple[str | None, list[dict[str, Any]]]:
    outline_path = book_dir / "outline.yaml"
    if not outline_path.is_file():
        errors.append(f"{outline_path}: missing outline.yaml")
        return None, []

    data = load_yaml(outline_path, errors)
    if not isinstance(data, dict):
        errors.append(f"{outline_path}: top-level YAML value must be a mapping")
        return None, []

    book_meta = data.get("book")
    if not isinstance(book_meta, dict):
        errors.append(f"{outline_path}: missing `book` metadata mapping")
        return None, []

    for req in ("title", "author", "licenses"):
        if not book_meta.get(req):
            errors.append(f"{outline_path}: missing `book.{req}`")

    prose_spdx: str | None = None
    licenses = book_meta.get("licenses")
    if isinstance(licenses, dict):
        pf = licenses.get("prose_and_figures")
        if isinstance(pf, dict) and pf.get("spdx"):
            prose_spdx = normalize_spdx(str(pf["spdx"]))
            if prose_spdx not in COMPATIBLE_ADAPT_PROSE:
                errors.append(
                    f"{outline_path}: unsupported `book.licenses.prose_and_figures.spdx` "
                    f"'{prose_spdx}' (supported: {sorted(COMPATIBLE_ADAPT_PROSE)})"
                )
        else:
            errors.append(f"{outline_path}: missing `book.licenses.prose_and_figures.spdx`")

    chapters = data.get("chapters")
    if not isinstance(chapters, list) or not chapters:
        errors.append(f"{outline_path}: `chapters` must be a non-empty list")
        return prose_spdx, []

    seen_slugs: set[str] = set()
    for idx, ch in enumerate(chapters, start=1):
        if not isinstance(ch, dict):
            errors.append(f"{outline_path}: chapter entry #{idx} must be a mapping")
            continue
        slug = str(ch.get("slug", "")).strip()
        if not slug:
            errors.append(f"{outline_path}: chapter entry #{idx} missing `slug`")
            continue
        if slug in seen_slugs:
            errors.append(f"{outline_path}: duplicate chapter slug '{slug}'")
        seen_slugs.add(slug)

        for field in ("number", "title", "file", "sources_file", "status", "target_words", "ramp_0_to_100", "sections"):
            if field not in ch or not ch[field]:
                errors.append(f"{outline_path} [{slug}]: missing required field `{field}`")

        status = str(ch.get("status", "")).strip().lower()
        if status in {"drafted", "reviewed", "complete", "published"}:
            ch_file = book_dir / str(ch.get("file", ""))
            src_file = book_dir / str(ch.get("sources_file", ""))
            if not ch_file.is_file():
                errors.append(f"{outline_path} [{slug}]: status is '{status}' but chapter file {ch_file} does not exist")
            if not src_file.is_file():
                errors.append(f"{outline_path} [{slug}]: status is '{status}' but sources file {src_file} does not exist")

    return prose_spdx, chapters


def validate_manifest(
    manifest_path: Path,
    prose_spdx: str,
    known_slugs: set[str],
    errors: list[str],
) -> tuple[int, int]:
    data = load_yaml(manifest_path, errors)
    if not isinstance(data, dict):
        errors.append(f"{manifest_path}: top-level YAML value must be a mapping")
        return 0, 0

    chapter_slug = str(data.get("chapter", "")).strip()
    if not chapter_slug:
        errors.append(f"{manifest_path}: missing `chapter` slug")
    elif known_slugs and chapter_slug not in known_slugs:
        errors.append(f"{manifest_path}: `chapter` '{chapter_slug}' does not match any slug in outline.yaml")

    if not str(data.get("title", "")).strip():
        errors.append(f"{manifest_path}: missing `title`")

    sources = data.get("sources")
    if not isinstance(sources, list) or not sources:
        errors.append(f"{manifest_path}: `sources` must be a non-empty list")
        return 0, 0

    allowed_adapt = COMPATIBLE_ADAPT_PROSE.get(prose_spdx, set())
    seen_ids: set[str] = set()
    adapt_count = 0
    facts_count = 0

    for idx, src in enumerate(sources, start=1):
        if not isinstance(src, dict):
            errors.append(f"{manifest_path}: source #{idx} must be a mapping")
            continue

        sid = str(src.get("id", "")).strip()
        label = sid or f"source#{idx}"
        if not sid:
            errors.append(f"{manifest_path} [{label}]: missing `id`")
        elif sid in seen_ids:
            errors.append(f"{manifest_path} [{label}]: duplicate source id '{sid}'")
        seen_ids.add(sid)

        for req in ("mode", "title", "authors", "year", "url", "license", "license_verified_at"):
            val = str(src.get(req, "")).strip()
            if not val or PLACEHOLDER_RE.match(val):
                errors.append(f"{manifest_path} [{label}]: missing or placeholder `{req}`")

        sections = src.get("sections_informed")
        if not isinstance(sections, list) or not sections:
            errors.append(f"{manifest_path} [{label}]: `sections_informed` must be a non-empty list")

        insights = src.get("explanatory_insights")
        if not isinstance(insights, list) or not insights or not all(isinstance(x, str) and x.strip() for x in insights):
            errors.append(f"{manifest_path} [{label}]: `explanatory_insights` must be a non-empty list of strings")
            insights = []

        mode = str(src.get("mode", "")).strip()
        norm_lic = normalize_spdx(str(src.get("license", "")))

        if mode == "adapt_prose":
            adapt_count += 1
            if norm_lic not in allowed_adapt:
                errors.append(
                    f"{manifest_path} [{label}]: license '{src.get('license')}' (normalized '{norm_lic}') "
                    f"is incompatible with `adapt_prose` under book prose license '{prose_spdx}'. "
                    f"Route restricted or copyleft-incompatible sources through `facts_only` clean-room extraction."
                )
            attr = str(src.get("attribution_text", "")).strip()
            if not attr or PLACEHOLDER_RE.match(attr):
                errors.append(f"{manifest_path} [{label}]: `adapt_prose` source requires non-empty `attribution_text`")

        elif mode == "facts_only":
            facts_count += 1
            if src.get("attribution_text"):
                errors.append(
                    f"{manifest_path} [{label}]: `facts_only` clean-room source must omit `attribution_text` "
                    f"so restricted works are not listed as adapted prose"
                )
            joined = " ".join(insights)
            if "clean-room" not in joined.lower() and "clean room" not in joined.lower():
                errors.append(
                    f"{manifest_path} [{label}]: `facts_only` insights must record clean-room extraction provenance"
                )
            for item in insights:
                if item.lstrip().startswith(">"):
                    errors.append(
                        f"{manifest_path} [{label}]: `facts_only` contains blockquote lines; strip all original expression"
                    )
                for match in LONG_QUOTE_RE.finditer(item):
                    quoted_words = match.group(1).split()
                    if len(quoted_words) >= 6:
                        snippet = " ".join(quoted_words[:8])
                        errors.append(
                            f"{manifest_path} [{label}]: `facts_only` contains a >=6-word quoted phrase "
                            f"(\"{snippet}...\"); strip verbatim quotes across the clean-room boundary"
                        )
        else:
            errors.append(f"{manifest_path} [{label}]: invalid `mode` '{mode}' (expected 'adapt_prose' or 'facts_only')")

    if adapt_count == 0:
        errors.append(
            f"{manifest_path}: chapter has 0 `adapt_prose` open-licensed human sources; "
            f"harvest at least one verified open-licensed human explanation to ground prose voice"
        )

    return adapt_count, facts_count


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate textbook outline and chapter source manifests.")
    parser.add_argument("--book-dir", default="book", help="Path to book directory (default: book)")
    parser.add_argument("--chapter", default=None, help="Optional chapter slug to validate a single manifest")
    args = parser.parse_args()

    book_dir = Path(args.book_dir)
    errors: list[str] = []

    prose_spdx, chapters = validate_outline(book_dir, errors)
    known_slugs = {str(ch.get("slug", "")).strip() for ch in chapters if isinstance(ch, dict)}

    sources_dir = book_dir / "sources"
    if not sources_dir.is_dir():
        errors.append(f"{sources_dir}: missing sources directory")
        manifests: list[Path] = []
    elif args.chapter:
        target = sources_dir / f"{args.chapter}.yaml"
        if not target.is_file():
            errors.append(f"{target}: manifest file not found")
            manifests = []
        else:
            manifests = [target]
    else:
        manifests = sorted(sources_dir.glob("*.yaml"))
        if not manifests:
            errors.append(f"{sources_dir}: no *.yaml source manifests found")

    total_adapt = 0
    total_facts = 0
    if prose_spdx:
        for mf in manifests:
            a_cnt, f_cnt = validate_manifest(mf, prose_spdx, known_slugs, errors)
            total_adapt += a_cnt
            total_facts += f_cnt

    if errors:
        print(f"SOURCE VALIDATION FAILED ({len(errors)} error(s)):", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print(
        f"OK: validated {book_dir / 'outline.yaml'} ({len(chapters)} chapters, prose license {prose_spdx}) "
        f"and {len(manifests)} source manifest(s) "
        f"({total_adapt} adapt_prose, {total_facts} facts_only; 0 violations)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
