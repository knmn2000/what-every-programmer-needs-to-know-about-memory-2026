#!/usr/bin/env python3
"""Visual and structural gate for monograph figures.

Input is a chapter or snippet `.typ` file, or a `.tex` file. Each `#figure(...)` block in a `.typ` file
is checked on its own. A `.typ` file with no `#figure(...)` is treated as one bare drawing.

Typst figures must:
1. Avoid the v1.0 look: no `mp-shadow`, `mp-block`, `mp-pastel-*` or other `mp-*` fills, no gradients.
2. Use only colors defined in the figure library, and at most one accent family per figure.
3. Never call `scale(...)`; text inside a scaled figure stops matching the body text.
4. Compile alone, with no warnings, to PDF and 300 PPI PNG.
5. Fit the column (or the full text width) and stay under the height limit.
6. Keep a width-to-height ratio between 0.75 and 16, so a drawing is neither a tower nor a sliver.
7. Keep every mark inside the drawing's own box, so no arrow or label is clipped at the column edge.

This gate cannot see two labels that collide inside the drawing. Open the PNG and look.

Height limit, measured on the drawing without its caption, as a fraction of the text height:
0.28 for schematics. With `--allow-tall-plot`, 0.40 for tables, code listings, and plots that span the
full width.

The Typst scanner here is shared with slop_linter.py. It follows Typst's markup, code, and math modes, so a
parenthesis in a caption or a function named `scale` in a listing is never mistaken for figure code.

LaTeX files get the static checks only (`\\resizebox`, `\\scalebox`, `scale=`, shadows, tinted fills).
They are reported as STATIC ONLY because this gate does not run a TeX toolchain.

Exit status: 0 when every figure passes, 1 when any figure fails, 2 for usage or setup errors.
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import struct
import subprocess
import zlib
from collections.abc import Iterator
from dataclasses import dataclass, field
from pathlib import Path

PPI = 300
PT_PER_IN = 72.0

# US Letter with the monograph margins: 0.88in top, 0.94in bottom, 0.72in sides, 0.28in gutter.
TEXT_HEIGHT_IN = 11.0 - 0.88 - 0.94
TEXT_WIDTH_IN = 8.5 - 2 * 0.72
COLUMN_WIDTH_IN = (TEXT_WIDTH_IN - 0.28) / 2

SCHEMATIC_LIMIT = 0.28
TALL_LIMIT = 0.40
MIN_ASPECT, MAX_ASPECT = 0.75, 16.0

# The overflow probe draws the figure inside an empty border of BLEED points, at one pixel per point.
# Descenders of a last text line hang about 3 pt below the box, so the vertical slack is larger.
BLEED, SLACK_X, SLACK_Y = 12, 2, 4

NAMED_COLORS = "black|gray|silver|navy|blue|aqua|teal|eastern|purple|fuchsia|maroon|red|orange|yellow|olive|green|lime"
HEX_RE = re.compile(r'rgb\(\s*"#?([0-9a-fA-F]{3,8})"\s*\)')

TYPST_BANS = [
    (re.compile(r"\bmp-shadow\b"), "`mp-shadow` drop shadow"),
    (re.compile(r"\bmp-block\b"), "`mp-block` draws a shadow by default; use `mf-node`"),
    (re.compile(r"\bmp-(?:pastel-[a-z]+|cpu|cache|ctrl-dark|ctrl|ram|red)\b"), "v1.0 fill or accent color"),
    (re.compile(r"(?<![\w-])scale\("), "`scale(...)`; draw at final size"),
    (re.compile(r"\bgradient\."), "gradient fill"),
    (re.compile(r"\b(?:luma|cmyk|oklab|oklch|color\.\w+)\s*\("), "color outside the figure palette"),
    (re.compile(rf"\b(?:fill|stroke|paint)\s*:\s*(?:[\d.]+pt\s*\+\s*)?(?:{NAMED_COLORS})\b"), "named color outside the figure palette"),
]

LATEX_BANS = [
    (re.compile(r"\\resizebox\b"), "`\\resizebox`"),
    (re.compile(r"\\scalebox\b"), "`\\scalebox`"),
    (re.compile(r"(?<![A-Za-z])[xy]?scale\s*="), "`scale=`; draw at final size"),
    (re.compile(r"\b(?:drop|blur|circular)\s+shadow\b|\bshadows(?:\.blur)?\b|\bfuzzy shadow\b"), "shadow"),
]
LATEX_TINT_RE = re.compile(r"\bfill\s*=\s*([A-Za-z]+)(?:!(\d+))?")
LATEX_NEUTRALS = {"black", "gray", "white", "none", "lightgray"}
LATEX_MAX_TINT = 12


@dataclass
class Figure:
    name: str
    line: int
    source: str
    full_width: bool
    kind: str  # "schematic", "plot", "table", or "listing"
    errors: list[str] = field(default_factory=list)
    report: list[str] = field(default_factory=list)

    def limit(self, allow_tall: bool) -> float:
        tall_ok = self.kind in ("table", "listing") or (self.kind == "plot" and self.full_width)
        return TALL_LIMIT if allow_tall and tall_ok else SCHEMATIC_LIMIT


# ---------------------------------------------------------------------------
# Typst scanner
# ---------------------------------------------------------------------------

IDENT_RE = re.compile(r"[A-Za-z_][\w-]*(?:\.[A-Za-z_][\w-]*)*")
URL_RE = re.compile(r"https?://[^\s\[\]()<>\"`]*")
STATEMENTS = {"let", "set", "show", "import", "include"}
BLOCK_KEYWORDS = {"if", "for", "while"}


@dataclass
class Node:
    """One construct in a Typst file. Plain text between nodes is not recorded."""

    kind: str  # "comment", "raw", "math", "string", "markup" for [...], or "code" for a call or statement
    start: int
    end: int
    name: str = ""  # function or keyword of a "code" node
    children: list[Node] = field(default_factory=list)

    def walk(self) -> Iterator[Node]:
        for child in self.children:
            yield child
            yield from child.walk()


class Scanner:
    """Finds the nodes of a Typst file. Typst itself reports unclosed delimiters when the file compiles."""

    def __init__(self, src: str) -> None:
        self.src = src
        self.root = Node("markup", 0, len(src))
        self.root.children, _ = self.markup(0, top=True)

    def markup(self, i: int, top: bool = False) -> tuple[list[Node], int]:
        """Read markup from `i` to its closing `]`, or to the end of the file at the top level."""
        src, nodes, depth = self.src, [], 0
        while i < len(src):
            if src[i] == "\\":
                i += 2
            elif url := URL_RE.match(src, i):
                i = url.end()
            elif node := self.shared(i) or (self.expression(i) if src[i] == "#" else None):
                nodes.append(node)
                i = node.end
            else:
                if src[i] == "]":
                    if depth == 0 and not top:
                        return nodes, i
                    depth = max(0, depth - 1)
                depth += src[i] == "["
                i += 1
        return nodes, len(src)

    def shared(self, i: int) -> Node | None:
        """A comment, raw text, or math, which look the same in markup and in code."""
        src = self.src
        if src.startswith("//", i):
            end = src.find("\n", i)
            return Node("comment", i, len(src) if end < 0 else end)
        if src.startswith("/*", i):
            depth, j = 1, i + 2
            while depth and (m := re.compile(r"/\*|\*/").search(src, j)):
                depth += 1 if m.group() == "/*" else -1
                j = m.end()
            return Node("comment", i, len(src) if depth else j)
        if src[i] == "`":
            ticks = re.compile("`+").match(src, i).group()
            if len(ticks) == 2:
                return Node("raw", i, i + 2)
            end = src.find(ticks, i + len(ticks))
            return Node("raw", i, end + len(ticks)) if end >= 0 else None
        return self.math(i) if src[i] == "$" else None

    def math(self, i: int) -> Node | None:
        src, j = self.src, i + 1
        while j < len(src):
            if src[j] == "$":
                return Node("math", i, j + 1)
            if src[j] == "\\":
                j += 2
            elif src[j] == '"' and (text := self.string(j)):
                j = text.end
            else:
                j += 1
        return None

    def string(self, i: int) -> Node | None:
        m = re.compile(r'"(?:\\.|[^"\\])*"', re.S).match(self.src, i)
        return Node("string", i, m.end()) if m else None

    def content(self, i: int) -> Node:
        children, end = self.markup(i + 1)
        return Node("markup", i, min(end + 1, len(self.src)), children=children)

    def code(self, i: int, stop: str) -> tuple[list[Node], int]:
        """Read code from `i` up to the first unnested character of `stop`, which is not consumed."""
        src, nodes = self.src, []
        while i < len(src) and src[i] not in stop:
            node = self.shared(i) or (self.string(i) if src[i] == '"' else None)
            if node is None and src[i] == "[":
                node = self.content(i)
            if node:
                nodes.append(node)
                i = node.end
            elif src[i] in "({":
                inner, i = self.group(i)
                nodes += inner
            elif word := IDENT_RE.match(src, i):
                i = word.end()
                if src[i : i + 1] in ("(", "["):
                    nodes.append(self.call(word.start(), i, word.group()))
                    i = nodes[-1].end
            else:
                i += 1
        return nodes, i

    def group(self, i: int) -> tuple[list[Node], int]:
        nodes, end = self.code(i + 1, ")" if self.src[i] == "(" else "}")
        return nodes, min(end + 1, len(self.src))

    def call(self, start: int, i: int, name: str) -> Node:
        """Read argument groups, trailing content blocks and method calls that follow `name`."""
        src, node = self.src, Node("code", start, i, name)
        while True:
            if src[i : i + 1] == "(":
                inner, i = self.group(i)
                node.children += inner
            elif src[i : i + 1] == "[":
                node.children.append(self.content(i))
                i = node.children[-1].end
            elif method := re.compile(r"\.[A-Za-z_][\w-]*(?=[(\[])").match(src, i):
                i = method.end()
            else:
                node.end = i
                return node

    def expression(self, i: int) -> Node | None:
        """A code expression embedded in markup by `#`."""
        src, at = self.src, i + 1
        word = IDENT_RE.match(src, at)
        if word is None:
            if src[at : at + 1] == "[":
                return Node("code", i, (body := self.content(at)).end, children=[body])
            if src[at : at + 1] in ("(", "{"):
                nodes, end = self.group(at)
                return Node("code", i, end, children=nodes)
            return self.string(at) if src[at : at + 1] == '"' else None
        name, at = word.group(), word.end()
        if name in STATEMENTS:
            nodes, end = self.code(at, "\n;]")
            return Node("code", i, end, name, nodes)
        if name == "context":
            at += len(src[at:]) - len(src[at:].lstrip(" "))
            inner = self.expression(at - 1)
            return Node("code", i, inner.end, name, [inner]) if inner else Node("code", i, at, name)
        if name in BLOCK_KEYWORDS:
            nodes, end = self.code(at, "\n[{")
            while src[end : end + 1] in ("[", "{"):
                if src[end] == "[":
                    nodes.append(self.content(end))
                    end = nodes[-1].end
                else:
                    inner, end = self.group(end)
                    nodes += inner
                if branch := re.compile(r"\s*else\b[^\n\[{]*(?=[\[{])").match(src, end):
                    end = branch.end()
                else:
                    break
            return Node("code", i, end, name, nodes)
        return self.call(i, at, name)


def without(src: str, nodes: Iterator[Node], kinds: set[str]) -> str:
    """`src` with every node of the given kinds blanked. Offsets and line numbers do not move."""
    for node in nodes:
        if node.kind in kinds:
            text = src[node.start : node.end]
            src = src[: node.start] + re.sub(r"[^\n]", " ", text) + src[node.end :]
    return src


def figure_nodes(node: Node, above: tuple[Node, ...] = ()) -> Iterator[tuple[Node, tuple[Node, ...]]]:
    """Every outermost figure that is placed in the document, with the nodes around it."""
    for child in node.children:
        if child.kind == "code" and child.name == "figure":
            yield child, above
        elif child.name not in STATEMENTS:
            yield from figure_nodes(child, (*above, child))


# ---------------------------------------------------------------------------
# Figure checks
# ---------------------------------------------------------------------------


def load_palette(library: Path) -> set[str]:
    return {m.lower() for m in HEX_RE.findall(library.read_text(encoding="utf-8"))}


def static_errors(source: str, palette: set[str]) -> list[str]:
    code = without(source, Scanner(source).root.walk(), {"comment", "raw", "math"})
    errors = [f"disallowed: {what}" for rx, what in TYPST_BANS if rx.search(code)]
    stray = sorted({h.lower() for h in HEX_RE.findall(code)} - palette)
    if stray:
        errors.append("color literal(s) outside the figure palette: " + ", ".join("#" + h for h in stray))
    slate = re.search(r'"slate"|\bmf-accent-slate\b', code)
    brick = re.search(r"\baccent\s*:\s*true\b|\bmf-accent(?!-slate)\b", code)
    if slate and brick:
        errors.append("two accent colors in one figure; keep brick red or slate, not both")
    return errors


def find_figures(src: str, stem: str, force_full_width: bool) -> list[Figure]:
    """Every figure in the file. A file with neither a figure nor a heading is one bare drawing."""
    root = Scanner(src).root
    found = list(figure_nodes(root))
    if not found and not re.search(r"^=+\s", without(src, root.walk(), {"comment", "raw"}), re.M):
        found = [(root, ())]
    figures = []
    for i, (node, above) in enumerate(found, start=1):
        block = src[node.start : node.end]
        label = re.match(r"\s*<([\w:.-]+)>", src[node.end :])
        called = {n.name for n in node.walk() if n.kind == "code"}
        multiline_raw = any(n.kind == "raw" and "\n" in src[n.start : n.end] for n in node.walk())
        if "mf-plot" in called:
            kind = "plot"
        elif "table" in called and "kind: image" not in block:
            kind = "table"
        else:
            kind = "listing" if multiline_raw else "schematic"
        scopes = [block, *(src[n.start : n.end] for n in above if n.name == "place")]
        figures.append(
            Figure(
                name=f"{stem}-{label.group(1) if label else f'fig{i}'}",
                line=src.count("\n", 0, node.start) + 1,
                source=block if node is root or block.startswith("#") else "#" + block,
                full_width=force_full_width or any(re.search(r'scope:\s*"parent"', s) for s in scopes),
                kind=kind,
            )
        )
    return figures


def preamble(src: str, source_dir: Path, root: Path) -> str:
    """The file's imports and top-level `#let` bindings, with paths made absolute from `root`."""
    parts = [src[n.start : n.end] for n in Scanner(src).root.children if n.name in ("import", "let")]
    return absolutize("\n".join(parts), source_dir, root)


def absolutize(code: str, source_dir: Path, root: Path) -> str:
    """Rewrite relative file paths so the figure compiles from another folder."""

    def fix(m: re.Match[str]) -> str:
        target = m.group(2)
        if target.startswith(("/", "@")):
            return m.group(0)
        resolved = (source_dir / target).resolve()
        return f'{m.group(1)}"/{resolved.relative_to(root).as_posix()}"'

    return re.sub(r'(#import\s+|\b(?:image|csv|json|yaml|toml|read)\(\s*)"([^"]+)"', fix, code)


def wrap(fig: Figure, head: str, library: str) -> str:
    width = TEXT_WIDTH_IN if fig.full_width else COLUMN_WIDTH_IN
    body = fig.source if fig.source.startswith("#figure(") else f"#figure([\n{fig.source}\n], kind: image)"
    # References and citations point outside the figure, so they print as plain placeholders here.
    return f"""#import "{library}": *
{head}
#let probe = "probe" in sys.inputs
#set page(width: {width}in, height: auto, margin: (x: 0pt, y: 3pt))
#set page(width: {width}in + {2 * BLEED}pt, margin: {BLEED}pt) if probe
#set text(font: "Libertinus Serif", size: 10.2pt, lang: "en")
#set par(leading: 0.56em)
#show raw.where(block: false): set text(font: "DejaVu Sans Mono", size: 0.83em)
#show ref: it => [[#str(it.target)]]
#show cite: it => [[#str(it.key)]]
#show figure: it => if probe {{ block(width: 100%, align(center, it.body)) }} else {{ block(width: 100%)[
  #context {{
    let natural = measure(it.body)
    let laid-out = measure(it.body, width: {width}in)
    [#metadata((w: natural.width / 1pt, h: laid-out.height / 1pt)) <figure-size>]
  }}
  #align(center, it.body)
  #if it.caption != none {{
    set text(size: 9.2pt)
    align(center, block(above: 0.55em, below: 0.15em, it.caption))
  }}
] }}
{body}
"""


def png_size(path: Path) -> tuple[int, int]:
    with path.open("rb") as fh:
        head = fh.read(24)
    if head[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path} is not a PNG")
    return struct.unpack(">II", head[16:24])


def png_rows(path: Path) -> list[bytearray]:
    """Decode an 8-bit RGB or RGBA PNG, the only kinds Typst writes."""
    data, at, width, stream, bpp = path.read_bytes(), 8, 0, b"", 4
    while at < len(data):
        size, tag = struct.unpack(">I4s", data[at : at + 8])
        body = data[at + 8 : at + 8 + size]
        if tag == b"IHDR":
            width, _, depth, color = struct.unpack(">IIBB", body[:10])
            if depth != 8 or color not in (2, 6):
                raise ValueError(f"{path}: unexpected PNG depth {depth}, color type {color}")
            bpp = 3 if color == 2 else 4
        elif tag == b"IDAT":
            stream += body
        at += size + 12
    raw, stride = zlib.decompress(stream), width * bpp
    rows, above = [], bytearray(stride)
    for start in range(0, len(raw), stride + 1):
        method, row = raw[start], bytearray(raw[start + 1 : start + 1 + stride])
        for i in range(stride if method else 0):
            left, up = row[i - bpp] if i >= bpp else 0, above[i]
            corner = above[i - bpp] if i >= bpp else 0
            if method == 4:
                guess = left + up - corner
                guess = min((left, up, corner), key=lambda v: abs(guess - v))
            else:
                guess = (0, left, up, (left + up) // 2)[method]
            row[i] = (row[i] + guess) & 0xFF
        rows.append(bytearray(b for i, b in enumerate(row) if i % bpp < 3))
        above = row
    return rows


def overflow_edges(png: Path) -> list[str]:
    """Sides on which the probe image has ink in its border."""
    rows = png_rows(png)
    x, y = 3 * (BLEED - SLACK_X), BLEED - SLACK_Y
    strips = {
        "top": rows[:y],
        "bottom": rows[-y:],
        "left": [r[:x] for r in rows],
        "right": [r[-x:] for r in rows],
    }
    return [side for side, strip in strips.items() if any(min(r) < 250 for r in strip)]


def run_typst(typst: str, args: list[str]) -> tuple[str, str | None]:
    """Return (stdout, problem). Any diagnostic at all counts as a problem."""
    res = subprocess.run([typst, *args], capture_output=True, text=True)
    noise = res.stderr.strip()
    return res.stdout, noise if res.returncode != 0 or noise else None


def render(fig: Figure, text: str, out_dir: Path, root: Path, typst: str, allow_tall: bool) -> None:
    wrapper = out_dir / f"{fig.name}.typ"
    pdf, png = wrapper.with_suffix(".pdf"), wrapper.with_suffix(".png")
    for stale in (pdf, png):
        stale.unlink(missing_ok=True)
    wrapper.write_text(text, encoding="utf-8")
    common = ["--root", str(root)]
    for extra, target in ((["--format", "pdf"], pdf), (["--format", "png", "--ppi", str(PPI)], png)):
        _, problem = run_typst(typst, ["compile", *common, *extra, str(wrapper), str(target)])
        if problem:
            fig.errors.append("Typst reported:\n      " + problem.replace("\n", "\n      "))
            return
    out, problem = run_typst(
        typst, ["eval", *common, "query(<figure-size>).map(m => m.value)", "--in", str(wrapper)]
    )
    if problem:
        fig.errors.append("could not measure the figure:\n      " + problem.replace("\n", "\n      "))
        return
    probe = out_dir / f"{fig.name}.probe.png"
    _, problem = run_typst(
        typst, ["compile", *common, "--input", "probe=1", "--ppi", "72", str(wrapper), str(probe)]
    )
    if problem:
        fig.errors.append("could not draw the overflow probe:\n      " + problem.replace("\n", "\n      "))
        return
    edges = overflow_edges(probe)
    probe.unlink()

    sizes = json.loads(out)
    if len(sizes) != 1:
        fig.errors.append(f"expected one figure in the block, found {len(sizes)}")
        return

    room_in = TEXT_WIDTH_IN if fig.full_width else COLUMN_WIDTH_IN
    # A drawing sized `width: 100%` has no natural width and reports zero; it fills the column.
    width_in, height_in = sizes[0]["w"] / PT_PER_IN or room_in, sizes[0]["h"] / PT_PER_IN
    if width_in > room_in + 0.01:
        fig.errors.append(f"drawing is {width_in:.2f} in wide but has {room_in:.2f} in")
    elif edges:
        fig.errors.append(f"ink runs past the drawing's {' and '.join(edges)} edge; an arrow or label is clipped")
    limit = fig.limit(allow_tall)
    share = height_in / TEXT_HEIGHT_IN
    if share > limit:
        fig.errors.append(
            f"drawing is {height_in:.2f} in tall, {share:.2f} of the text height (limit {limit:.2f}, "
            f"{limit * TEXT_HEIGHT_IN:.2f} in)"
        )
    aspect = width_in / height_in if height_in else float("inf")
    if not MIN_ASPECT <= aspect <= MAX_ASPECT:
        fig.errors.append(f"drawing has aspect ratio {aspect:.2f} (allowed {MIN_ASPECT} to {MAX_ASPECT:g})")
    px_w, px_h = png_size(png)
    fig.report += [
        f"drawing: {width_in:.2f} x {height_in:.2f} in, {share:.2f} of text height (limit {limit:.2f}), aspect {aspect:.2f}",
        f"PNG: {png}",
        f"     {px_w} x {px_h} px = {px_w / PPI:.2f} x {px_h / PPI:.2f} in at {PPI} PPI with caption",
        f"PDF: {pdf}",
    ]


def check_latex(path: Path) -> list[str]:
    errors = []
    for lineno, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
        line = re.sub(r"(?<!\\)%.*", "", raw)
        errors += [f"{path}:{lineno}: disallowed: {what}" for rx, what in LATEX_BANS if rx.search(line)]
        for color, tint in LATEX_TINT_RE.findall(line):
            if color.lower() in LATEX_NEUTRALS or color.startswith("mf"):
                continue
            if not tint or int(tint) > LATEX_MAX_TINT:
                shown = f"{color}!{tint}" if tint else color
                errors.append(f"{path}:{lineno}: disallowed: heavy fill `{shown}` (tint limit {LATEX_MAX_TINT})")
    return errors


def main() -> int:
    repo = Path(__file__).resolve().parent.parent
    ap = argparse.ArgumentParser(description="Check and render monograph figures.")
    ap.add_argument("files", nargs="+", type=Path, help=".typ chapters or snippets, or .tex files")
    ap.add_argument("--only", help="check only figures whose name contains this text")
    ap.add_argument("--allow-tall-plot", action="store_true", help="allow 0.40 text height for tables, listings, and full-width plots")
    ap.add_argument("--full-width", action="store_true", help="treat every figure as spanning both columns")
    ap.add_argument("--static-only", action="store_true", help="skip compiling")
    ap.add_argument("--library", type=Path, default=repo / "book" / "memfig.typ", help="figure library to import")
    ap.add_argument("--out-dir", type=Path, default=repo / "book" / "build" / "figures")
    args = ap.parse_args()

    typst = shutil.which("typst") or shutil.which("typst", path=str(Path.home() / ".local" / "bin"))
    if not args.static_only and typst is None and any(f.suffix == ".typ" for f in args.files):
        ap.error("typst not found on PATH or in ~/.local/bin")
    for f in [*args.files, args.library]:
        if not f.is_file():
            ap.error(f"{f} does not exist")

    # Typst can only read below its root, so the source, library, and output must share the repo.
    root = repo
    out_dir = args.out_dir.resolve()
    library_path = args.library.resolve()
    for p in [out_dir, library_path, *(f.resolve() for f in args.files if f.suffix == ".typ")]:
        if not p.is_relative_to(root):
            ap.error(f"{p} is outside {root}")
    out_dir.mkdir(parents=True, exist_ok=True)
    palette = load_palette(library_path)
    library = "/" + library_path.relative_to(root).as_posix()

    checked = failed = 0
    for path in args.files:
        if path.suffix == ".tex":
            errors = check_latex(path)
            checked += 1
            failed += bool(errors)
            print(f"{'FAIL' if errors else 'STATIC ONLY (not rendered)'}  {path}")
            print("".join(f"    - {e}\n" for e in errors), end="")
            continue
        src = path.read_text(encoding="utf-8")
        head = preamble(src, path.resolve().parent, root)
        figures = find_figures(src, path.stem, args.full_width)
        if not figures:
            print(f"NONE  {path} has headings and no figures")
            continue
        for fig in figures:
            if args.only and args.only not in fig.name:
                continue
            checked += 1
            fig.errors += static_errors(fig.source, palette)
            if not args.static_only:
                source_dir = path.resolve().parent
                fig.source = absolutize(fig.source, source_dir, root)
                render(fig, wrap(fig, head, library), out_dir, root, typst, args.allow_tall_plot)
            failed += bool(fig.errors)
            state = "FAIL" if fig.errors else "STATIC ONLY (not rendered)" if args.static_only else "PASS"
            print(f"{state}  {path}:{fig.line}  {fig.name} [{fig.kind}{', full width' if fig.full_width else ''}]")
            print("".join(f"    - {e}\n" for e in fig.errors) + "".join(f"    {r}\n" for r in fig.report), end="")

    if checked == 0 and args.only:
        ap.error("no figure matched")
    print(f"\n{checked - failed} of {checked} passed")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
