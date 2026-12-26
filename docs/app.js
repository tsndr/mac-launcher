import { getCacheStorage } from "./lib/github-client.js";
import {
  RELEASE_FETCH_TIMEOUT_MS,
  fetchLatestRelease,
  formatReleasePresentation,
  isSafeDmgAssetName,
} from "./lib/release-resolver.js";
import { fetchRepoStats } from "./lib/repo-stats.js";

const APPS = [
  { name: "Terminal", folder: "Utilities", tone: "lm-icon-obsidian", glyph: ">_" },
  { name: "TextEdit", folder: "Applications", tone: "lm-icon-slate", glyph: "Aa" },
  { name: "Sublime Text", folder: "Applications", tone: "lm-icon-orange", glyph: "S" },
  { name: "Notes", folder: "Applications", tone: "lm-icon-yellow", glyph: "N" },
  { name: "System Settings", folder: "Applications", tone: "lm-icon-steel", glyph: "S" },
  { name: "System Information", folder: "Utilities", tone: "lm-icon-blue", glyph: "i" },
  { name: "Safari", folder: "Applications", tone: "lm-icon-cerulean", glyph: "S" },
  { name: "Screenshot", folder: "Utilities", tone: "lm-icon-charcoal", glyph: "[]" },
  { name: "Script Editor", folder: "Utilities", tone: "lm-icon-royal", glyph: "{}" },
  { name: "Screen Sharing", folder: "Utilities", tone: "lm-icon-sky", glyph: "SS" },
  { name: "Shortcuts", folder: "Applications", tone: "lm-icon-violet", glyph: "Sh" },
  { name: "Stocks", folder: "Applications", tone: "lm-icon-midnight", glyph: "/\\" },
  { name: "Stickies", folder: "Applications", tone: "lm-icon-amber", glyph: "St" },
  { name: "Activity Monitor", folder: "Utilities", tone: "lm-icon-emerald", glyph: "~" },
  { name: "Audio MIDI Setup", folder: "Utilities", tone: "lm-icon-cyan", glyph: "AM" },
  { name: "Automator", folder: "Applications", tone: "lm-icon-indigo", glyph: "Au" },
  { name: "Visual Studio Code", folder: "Applications", tone: "lm-icon-vscode", glyph: "VS" },
  { name: "Calendar", folder: "Applications", tone: "lm-icon-red", glyph: "25" },
  { name: "Calculator", folder: "Applications", tone: "lm-icon-tangerine", glyph: "+=" },
  { name: "Mail", folder: "Applications", tone: "lm-icon-royal", glyph: "@" },
  { name: "Messages", folder: "Applications", tone: "lm-icon-green", glyph: "M" },
  { name: "Music", folder: "Applications", tone: "lm-icon-pink", glyph: "♪" },
  { name: "Xcode", folder: "Applications", tone: "lm-icon-apple-blue", glyph: "X" },
  { name: "Simulator", folder: "Xcode", tone: "lm-icon-light-sky", glyph: "[]" },
];

export function initThemeAndHero(deps = {}) {
  const doc = deps.document ?? document;
  const root = doc.documentElement;
  const themeBtn = doc.getElementById("theme-toggle");
  const shotButtons = Array.from(doc.querySelectorAll(".seg-btn"));
  const shotDark = doc.getElementById("hero-shot-dark");
  const shotLight = doc.getElementById("hero-shot-light");
  const storage =
    deps.storage !== undefined
      ? deps.storage
      : typeof localStorage !== "undefined"
        ? localStorage
        : null;

  function setTheme(theme) {
    root.setAttribute("data-theme", theme);
    if (storage) {
      try {
        storage.setItem("maclauncher-theme", theme);
      } catch {
        // Ignore storage errors in restricted browsing contexts.
      }
    }
  }

  function setHeroShot(mode) {
    for (const btn of shotButtons) {
      const active = btn.dataset.shot === mode;
      btn.classList.toggle("active", active);
      btn.setAttribute("aria-selected", String(active));
    }
    if (shotDark) {
      shotDark.classList.toggle("active", mode === "dark");
    }
    if (shotLight) {
      shotLight.classList.toggle("active", mode === "light");
    }
  }

  if (storage) {
    try {
      const saved = storage.getItem("maclauncher-theme");
      if (saved === "light" || saved === "dark") {
        setTheme(saved);
        setHeroShot(saved);
      }
    } catch {
      // Ignore storage errors in restricted browsing contexts.
    }
  }

  if (themeBtn) {
    themeBtn.addEventListener("click", () => {
      const next = root.getAttribute("data-theme") === "dark" ? "light" : "dark";
      setTheme(next);
      setHeroShot(next);
    });
  }

  for (const btn of shotButtons) {
    btn.addEventListener("click", () => setHeroShot(btn.dataset.shot));
  }
}

export function initCopyButtons(deps = {}) {
  const doc = deps.document ?? document;
  const nav =
    deps.navigator !== undefined
      ? deps.navigator
      : typeof navigator !== "undefined"
        ? navigator
        : null;
  const setTimer = deps.setTimeout ?? ((fn, ms) => window.setTimeout(fn, ms));
  const clearTimer = deps.clearTimeout ?? ((id) => window.clearTimeout(id));
  const liveRegion =
    deps.liveRegion !== undefined
      ? deps.liveRegion
      : typeof doc.querySelector === "function"
        ? doc.querySelector("[data-live-status]")
        : null;

  function announce(message) {
    if (!liveRegion) {
      return;
    }
    liveRegion.textContent = "";
    liveRegion.textContent = message;
  }

  const buttons = Array.from(doc.querySelectorAll("[data-copy]"));
  for (const button of buttons) {
    const originalLabel = (button.textContent || "Copy").trim() || "Copy";
    let resetTimer = null;

    button.addEventListener("click", async () => {
      const text = button.dataset?.copy ?? button.getAttribute?.("data-copy") ?? "";
      if (!text) {
        return;
      }
      if (resetTimer !== null) {
        clearTimer(resetTimer);
      }
      const canCopy = nav && nav.clipboard && typeof nav.clipboard.writeText === "function";
      if (!canCopy) {
        button.textContent = "Unavailable";
        button.classList?.remove("is-copied");
        announce("Clipboard unavailable");
      } else {
        try {
          await nav.clipboard.writeText(text);
          button.textContent = "Copied";
          button.classList?.add("is-copied");
          announce("Copied to clipboard");
        } catch {
          button.textContent = "Failed";
          button.classList?.remove("is-copied");
          announce("Copy failed");
        }
      }
      resetTimer = setTimer(() => {
        button.textContent = originalLabel;
        button.classList?.remove("is-copied");
        resetTimer = null;
      }, 1600);
    });
  }
}

export async function initLatestRelease(deps = {}) {
  const doc = deps.document ?? document;
  const win = deps.window ?? (typeof window !== "undefined" ? window : null);
  const storage = deps.storage !== undefined ? deps.storage : getCacheStorage(win);
  const fetchImpl = deps.fetch ?? globalThis.fetch;
  const now = deps.now ?? (() => Date.now());
  const setTimer = deps.setTimeout ?? globalThis.setTimeout;
  const clearTimer = deps.clearTimeout ?? globalThis.clearTimeout;
  const AbortControllerImpl = deps.AbortController ?? globalThis.AbortController;
  const timeoutMs = deps.timeoutMs ?? RELEASE_FETCH_TIMEOUT_MS;

  const downloadLinks = Array.from(doc.querySelectorAll("[data-download-link]"));
  const versionBadges = Array.from(doc.querySelectorAll("[data-release-version]"));
  const installDownloadText = doc.getElementById("install-download-text");
  const releaseMeta = doc.getElementById("release-meta");
  const releaseNotesLink = doc.querySelector("[data-release-notes-link]");
  const checksumCode = doc.querySelector("[data-checksum-code]");
  const checksumCopyBtn = doc.querySelector("[data-checksum-copy]");

  function applyRelease(release) {
    for (const link of downloadLinks) {
      link.href = release.downloadUrl;
    }

    if (release.version) {
      for (const badge of versionBadges) {
        badge.textContent = release.version;
        badge.hidden = false;
      }
    }

    const presentation = formatReleasePresentation(release);

    if (installDownloadText) {
      installDownloadText.textContent = presentation.installButtonLabel;
    }

    if (releaseNotesLink) {
      releaseNotesLink.href = presentation.notesUrl;
      releaseNotesLink.textContent = presentation.notesLabel;
    }

    if (releaseMeta) {
      releaseMeta.textContent = presentation.metaText;
    }

    if (isSafeDmgAssetName(release.assetName)) {
      const checksumCmd = `shasum -a 256 -c -- ${release.assetName}.sha256`;
      if (checksumCode) {
        checksumCode.textContent = checksumCmd;
      }
      if (checksumCopyBtn) {
        checksumCopyBtn.dataset.copy = checksumCmd;
      }
    }
  }

  const release = await fetchLatestRelease({
    storage,
    now,
    fetchImpl,
    setTimeoutImpl: setTimer,
    clearTimeoutImpl: clearTimer,
    AbortControllerImpl,
    timeoutMs,
  });

  if (release && (release.version !== null || release.isDirectDownload)) {
    applyRelease(release);
    return release;
  }

  return null;
}

export async function initRepoStars(deps = {}) {
  const doc = deps.document ?? document;
  const win = deps.window ?? (typeof window !== "undefined" ? window : null);
  const storage = deps.storage !== undefined ? deps.storage : getCacheStorage(win);
  const fetchImpl = deps.fetch ?? globalThis.fetch;
  const now = deps.now ?? (() => Date.now());
  const setTimer = deps.setTimeout ?? globalThis.setTimeout;
  const clearTimer = deps.clearTimeout ?? globalThis.clearTimeout;
  const AbortControllerImpl = deps.AbortController ?? globalThis.AbortController;
  const timeoutMs = deps.timeoutMs ?? RELEASE_FETCH_TIMEOUT_MS;

  const starCountBadges = Array.from(doc.querySelectorAll("[data-star-count]"));

  function applyStats(stats) {
    if (!stats || stats.stars <= 0) {
      return;
    }

    const formattedCount = stats.stars.toLocaleString("en-US");
    const unitLabel = stats.stars === 1 ? " star" : " stars";
    for (const badge of starCountBadges) {
      const valueEl =
        typeof badge.querySelector === "function"
          ? badge.querySelector("[data-star-count-value]")
          : null;
      const unitEl =
        typeof badge.querySelector === "function"
          ? badge.querySelector("[data-star-count-unit]")
          : null;
      if (valueEl) {
        valueEl.textContent = formattedCount;
        if (unitEl) {
          unitEl.textContent = unitLabel;
        }
      } else {
        badge.textContent = formattedCount;
      }
      badge.hidden = false;
    }
  }

  const stats = await fetchRepoStats({
    storage,
    now,
    fetchImpl,
    setTimeoutImpl: setTimer,
    clearTimeoutImpl: clearTimer,
    AbortControllerImpl,
    timeoutMs,
  });

  if (stats) {
    applyStats(stats);
    return stats;
  }

  return null;
}

export function initLauncherDemo(deps = {}) {
  const doc = deps.document ?? document;
  const input = doc.getElementById("demo-input");
  const clearBtn = doc.getElementById("demo-clear");
  const listEl = doc.getElementById("demo-results");
  const emptyEl = doc.getElementById("demo-empty");
  const divTop = doc.getElementById("demo-divider-top");
  const divBottom = doc.getElementById("demo-divider-bottom");
  const footerEl = doc.getElementById("demo-footer");
  const toastEl = doc.getElementById("demo-toast");

  if (!input || !clearBtn || !listEl || !emptyEl || !divTop || !divBottom || !footerEl || !toastEl) {
    return;
  }

  const frecency = new Map();
  const queryAffinity = new Map();

  function normalize(str) {
    return str
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLowerCase()
      .trim();
  }

  function splitWords(str) {
    return str
      .replace(/([a-z])([A-Z])/g, "$1 $2")
      .replace(/([a-zA-Z])(\d)/g, "$1 $2")
      .split(/[^a-zA-Z0-9]+/)
      .filter(Boolean)
      .map(normalize);
  }

  function scoreCandidate(query, app) {
    const target = normalize(app.name);
    const words = splitWords(app.name);
    const acronym = words.map((w) => w[0]).join("");
    const compact = query.replace(/\s+/g, "");

    if (target === query) return 1000;
    if (target.startsWith(query)) return 850 + (query.length / target.length) * 50;
    if (compact.length >= 2 && acronym.startsWith(compact)) {
      return 740 + (compact.length / Math.max(acronym.length, 1)) * 40;
    }
    for (let i = 0; i < words.length; i++) {
      if (words[i].startsWith(query)) {
        return 720 + (query.length / words[i].length) * 40 - Math.min(i, 5) * 6;
      }
    }
    const idx = target.indexOf(query);
    if (idx !== -1) {
      return 580 + Math.max(0, 25 - idx * 1.5) + (query.length / target.length) * 25;
    }

    let qi = 0;
    let consecutive = 0;
    let lastIdx = -1;
    let bonus = 0;
    let penalty = 0;
    for (let ti = 0; ti < target.length && qi < compact.length; ti++) {
      if (target[ti] === compact[qi]) {
        if (ti === 0 || " -_".includes(target[ti - 1])) bonus += 18;
        if (lastIdx !== -1) {
          if (ti === lastIdx + 1) {
            consecutive++;
            bonus += consecutive * 10;
          } else {
            consecutive = 0;
            penalty += (ti - lastIdx - 1) * 2.5;
          }
        } else {
          penalty += ti;
        }
        lastIdx = ti;
        qi++;
      }
    }
    if (qi !== compact.length) return null;
    const raw = 320 + bonus + (compact.length / target.length) * 40 - penalty;
    return Math.max(100, Math.min(560, raw));
  }

  function appendHighlightedName(container, displayName, query) {
    const norm = normalize(query);
    const lower = displayName.toLowerCase();
    const direct = lower.indexOf(norm);
    if (direct !== -1) {
      if (direct > 0) {
        container.appendChild(doc.createTextNode(displayName.slice(0, direct)));
      }
      const strong = doc.createElement("strong");
      strong.textContent = displayName.slice(direct, direct + norm.length);
      container.appendChild(strong);
      if (direct + norm.length < displayName.length) {
        container.appendChild(doc.createTextNode(displayName.slice(direct + norm.length)));
      }
      return;
    }

    const compact = norm.replace(/\s+/g, "");
    let qi = 0;
    let plainBuffer = "";
    for (let i = 0; i < displayName.length; i++) {
      const ch = displayName[i];
      if (qi < compact.length && normalize(ch) === compact[qi]) {
        if (plainBuffer) {
          container.appendChild(doc.createTextNode(plainBuffer));
          plainBuffer = "";
        }
        const strong = doc.createElement("strong");
        strong.textContent = ch;
        container.appendChild(strong);
        qi++;
      } else {
        plainBuffer += ch;
      }
    }
    if (plainBuffer) {
      container.appendChild(doc.createTextNode(plainBuffer));
    }
  }

  let currentResults = [];
  let selectedIndex = 0;
  let toastTimer = null;

  function showToast(msg) {
    toastEl.textContent = msg;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      toastEl.textContent = "";
    }, 3200);
  }

  function renderRows(normQuery) {
    const fragment = doc.createDocumentFragment();
    currentResults.forEach((item, idx) => {
      const isSel = idx === selectedIndex;

      const li = doc.createElement("li");
      li.className = isSel ? "lm-row selected" : "lm-row";
      li.setAttribute("role", "option");
      li.setAttribute("aria-selected", String(isSel));
      li.dataset.idx = String(idx);

      const icon = doc.createElement("div");
      icon.className = `lm-app-icon ${item.app.tone}`;
      icon.textContent = item.app.glyph;

      const rowText = doc.createElement("div");
      rowText.className = "lm-row-text";

      const appName = doc.createElement("span");
      appName.className = "lm-app-name";
      appendHighlightedName(appName, item.app.name, normQuery);
      rowText.appendChild(appName);

      const badgeWrap = doc.createElement("div");
      badgeWrap.className = "lm-badge-wrap";

      if (item.boosted) {
        const boost = doc.createElement("span");
        boost.className = "lm-boost";
        boost.textContent = "Boosted";
        badgeWrap.appendChild(boost);
      }

      if (isSel) {
        const pill = doc.createElement("span");
        pill.className = "lm-open-pill";
        pill.textContent = "Open";
        badgeWrap.appendChild(pill);
      }

      li.appendChild(icon);
      li.appendChild(rowText);
      li.appendChild(badgeWrap);
      fragment.appendChild(li);
    });

    listEl.replaceChildren(fragment);
  }

  function search(rawQuery) {
    const q = normalize(rawQuery);
    clearBtn.hidden = rawQuery.length === 0;

    if (!q) {
      currentResults = [];
      selectedIndex = 0;
      divTop.hidden = true;
      divBottom.hidden = true;
      listEl.hidden = true;
      emptyEl.hidden = true;
      footerEl.hidden = true;
      return;
    }

    const matches = [];
    for (const app of APPS) {
      const base = scoreCandidate(q, app);
      if (base === null) continue;
      let total = base;
      const f = frecency.get(app.name) || 0;
      if (f > 0) total += Math.min(180, Math.log2(1 + f) * 35);
      const affKey = `${q}|${app.name}`;
      const aff = queryAffinity.get(affKey) || 0;
      if (aff > 0) total += Math.min(320, Math.log2(1 + aff) * 110);
      matches.push({ app, score: total, boosted: f > 0 || aff > 0 });
    }

    matches.sort((a, b) => {
      if (b.score !== a.score) return b.score - a.score;
      if (a.app.name.length !== b.app.name.length) return a.app.name.length - b.app.name.length;
      return a.app.name.localeCompare(b.app.name);
    });

    currentResults = matches.slice(0, 6);
    selectedIndex = 0;

    divTop.hidden = false;
    if (currentResults.length === 0) {
      listEl.hidden = true;
      emptyEl.hidden = false;
      divBottom.hidden = true;
      footerEl.hidden = true;
    } else {
      listEl.hidden = false;
      emptyEl.hidden = true;
      divBottom.hidden = false;
      footerEl.hidden = false;
      renderRows(q);
    }
  }

  function activateSelected(revealInFinder = false) {
    const item = currentResults[selectedIndex];
    if (!item) return;
    if (revealInFinder) {
      showToast(`Revealed "${item.app.name}.app" in /${item.app.folder}`);
      return;
    }
    const q = normalize(input.value);
    frecency.set(item.app.name, (frecency.get(item.app.name) || 0) + 1);
    if (q) {
      queryAffinity.set(`${q}|${item.app.name}`, (queryAffinity.get(`${q}|${item.app.name}`) || 0) + 1);
      for (let len = 1; len <= Math.min(4, q.length - 1); len++) {
        const pref = q.slice(0, len);
        queryAffinity.set(`${pref}|${item.app.name}`, (queryAffinity.get(`${pref}|${item.app.name}`) || 0) + 0.6);
      }
    }
    showToast(`Launched ${item.app.name}. Frecency & "${q}" affinity boosted.`);
    search(input.value);
  }

  input.addEventListener("input", () => search(input.value));

  input.addEventListener("keydown", (e) => {
    if (e.key === "ArrowDown" && currentResults.length > 0) {
      e.preventDefault();
      selectedIndex = (selectedIndex + 1) % currentResults.length;
      renderRows(normalize(input.value));
    } else if (e.key === "ArrowUp" && currentResults.length > 0) {
      e.preventDefault();
      selectedIndex = (selectedIndex - 1 + currentResults.length) % currentResults.length;
      renderRows(normalize(input.value));
    } else if (e.key === "Enter" && currentResults.length > 0) {
      e.preventDefault();
      activateSelected(e.metaKey || e.ctrlKey);
    } else if (e.key === "Escape") {
      e.preventDefault();
      input.value = "";
      search("");
    }
  });

  clearBtn.addEventListener("click", () => {
    input.value = "";
    search("");
    input.focus();
  });

  listEl.addEventListener("click", (e) => {
    const row = e.target.closest(".lm-row");
    if (!row) return;
    selectedIndex = Number(row.dataset.idx);
    activateSelected(e.metaKey || e.ctrlKey);
  });

  for (const chip of doc.querySelectorAll(".chip")) {
    chip.addEventListener("click", () => {
      input.value = chip.dataset.query || "";
      search(input.value);
      input.focus();
    });
  }

  search(input.value);
}

if (typeof document !== "undefined" && typeof window !== "undefined") {
  initThemeAndHero();
  initCopyButtons();
  initLauncherDemo();
  initLatestRelease();
  initRepoStars();
}
