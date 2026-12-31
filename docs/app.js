"use strict";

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
