(() => {
  const root = document.documentElement;
  const themeBtn = document.getElementById("theme-toggle");
  const shotButtons = document.querySelectorAll(".seg-btn");
  const shotDark = document.getElementById("hero-shot-dark");
  const shotLight = document.getElementById("hero-shot-light");

  // Theme toggle (syncs hero screenshot switcher cleanly)
  function setTheme(theme) {
    root.setAttribute("data-theme", theme);
    try {
      localStorage.setItem("maclauncher-theme", theme);
    } catch (_) {}
  }

  function setHeroShot(mode) {
    shotButtons.forEach((btn) => {
      const active = btn.dataset.shot === mode;
      btn.classList.toggle("active", active);
      btn.setAttribute("aria-selected", String(active));
    });
    shotDark.classList.toggle("active", mode === "dark");
    shotLight.classList.toggle("active", mode === "light");
  }

  try {
    const saved = localStorage.getItem("maclauncher-theme");
    if (saved === "light" || saved === "dark") {
      setTheme(saved);
      setHeroShot(saved);
    }
  } catch (_) {}

  themeBtn.addEventListener("click", () => {
    const next = root.getAttribute("data-theme") === "dark" ? "light" : "dark";
    setTheme(next);
    setHeroShot(next);
  });

  shotButtons.forEach((btn) => {
    btn.addEventListener("click", () => setHeroShot(btn.dataset.shot));
  });

  // Copy buttons
  document.querySelectorAll(".copy-btn").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const text = btn.getAttribute("data-copy") || "";
      try {
        await navigator.clipboard.writeText(text);
        const prev = btn.textContent;
        btn.textContent = "Copied";
        setTimeout(() => {
          btn.textContent = prev;
        }, 1400);
      } catch (_) {}
    });
  });

  // Interactive Launcher Playground (faithful port of SearchEngine.swift scoring)
  const APPS = [
    { name: "Terminal", folder: "Utilities", color: "#1c212c", glyph: ">_" },
    { name: "TextEdit", folder: "Applications", color: "#64748b", glyph: "Aa" },
    { name: "Sublime Text", folder: "Applications", color: "#ea580c", glyph: "S" },
    { name: "Notes", folder: "Applications", color: "#eab308", glyph: "N" },
    { name: "System Settings", folder: "Applications", color: "#475569", glyph: "S" },
    { name: "System Information", folder: "Utilities", color: "#3b82f6", glyph: "i" },
    { name: "Safari", folder: "Applications", color: "#0284c7", glyph: "S" },
    { name: "Screenshot", folder: "Utilities", color: "#334155", glyph: "[]" },
    { name: "Script Editor", folder: "Utilities", color: "#2563eb", glyph: "{}" },
    { name: "Screen Sharing", folder: "Utilities", color: "#0ea5e9", glyph: "SS" },
    { name: "Shortcuts", folder: "Applications", color: "#7c3aed", glyph: "Sh" },
    { name: "Stocks", folder: "Applications", color: "#0f172a", glyph: "/\\" },
    { name: "Stickies", folder: "Applications", color: "#f59e0b", glyph: "St" },
    { name: "Activity Monitor", folder: "Utilities", color: "#10b981", glyph: "~" },
    { name: "Audio MIDI Setup", folder: "Utilities", color: "#06b6d4", glyph: "AM" },
    { name: "Automator", folder: "Applications", color: "#6366f1", glyph: "Au" },
    { name: "Visual Studio Code", folder: "Applications", color: "#007acc", glyph: "VS" },
    { name: "Calendar", folder: "Applications", color: "#ef4444", glyph: "25" },
    { name: "Calculator", folder: "Applications", color: "#f97316", glyph: "+=" },
    { name: "Mail", folder: "Applications", color: "#2563eb", glyph: "@" },
    { name: "Messages", folder: "Applications", color: "#22c55e", glyph: "M" },
    { name: "Music", folder: "Applications", color: "#ec4899", glyph: "♪" },
    { name: "Xcode", folder: "Applications", color: "#0a84ff", glyph: "X" },
    { name: "Simulator", folder: "Xcode", color: "#38bdf8", glyph: "[]" }
  ];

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

    // Fuzzy subsequence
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

  function highlightName(displayName, query) {
    const norm = normalize(query);
    const lower = displayName.toLowerCase();
    const direct = lower.indexOf(norm);
    if (direct !== -1) {
      return (
        escapeHtml(displayName.slice(0, direct)) +
        "<strong>" +
        escapeHtml(displayName.slice(direct, direct + norm.length)) +
        "</strong>" +
        escapeHtml(displayName.slice(direct + norm.length))
      );
    }
    const compact = norm.replace(/\s+/g, "");
    let qi = 0;
    let html = "";
    for (let i = 0; i < displayName.length; i++) {
      const ch = displayName[i];
      if (qi < compact.length && normalize(ch) === compact[qi]) {
        html += "<strong>" + escapeHtml(ch) + "</strong>";
        qi++;
      } else {
        html += escapeHtml(ch);
      }
    }
    return html;
  }

  function escapeHtml(str) {
    return str.replace(/[&<>"']/g, (c) => ({
      "&": "&amp;",
      "<": "&lt;",
      ">": "&gt;",
      '"': "&quot;",
      "'": "&#39;"
    }[c]));
  }

  const input = document.getElementById("demo-input");
  const clearBtn = document.getElementById("demo-clear");
  const listEl = document.getElementById("demo-results");
  const emptyEl = document.getElementById("demo-empty");
  const divTop = document.getElementById("demo-divider-top");
  const divBottom = document.getElementById("demo-divider-bottom");
  const footerEl = document.getElementById("demo-footer");
  const toastEl = document.getElementById("demo-toast");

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

  function renderRows(normQuery) {
    listEl.innerHTML = currentResults
      .map((item, idx) => {
        const isSel = idx === selectedIndex;
        return `
          <li class="lm-row${isSel ? " selected" : ""}" role="option" aria-selected="${isSel}" data-idx="${idx}">
            <div class="lm-app-icon" style="background:${item.app.color}">${escapeHtml(item.app.glyph)}</div>
            <div class="lm-row-text">
              <span class="lm-app-name">${highlightName(item.app.name, normQuery)}</span>
            </div>
            <div class="lm-badge-wrap">
              ${item.boosted ? '<span class="lm-boost">Boosted</span>' : ""}
              ${isSel ? '<span class="lm-open-pill">Open</span>' : ""}
            </div>
          </li>`;
      })
      .join("");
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

  document.querySelectorAll(".chip").forEach((chip) => {
    chip.addEventListener("click", () => {
      input.value = chip.dataset.query || "";
      search(input.value);
      input.focus();
    });
  });

  // Initial render
  search(input.value);
})();
