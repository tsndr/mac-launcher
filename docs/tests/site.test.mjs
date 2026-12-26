import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  DEFAULT_CACHE_TTL_MS,
  DEFAULT_RATE_LIMIT_BACKOFF_MS,
  DEFAULT_STALE_TTL_MS,
  MAX_RATE_LIMIT_BACKOFF_MS,
  RATE_LIMIT_STORAGE_KEY,
  fetchJsonWithTimeout,
  getCacheStorage,
  isRateLimited,
  parseRateLimitBackoffMs,
  readCacheEntry,
  recordRateLimit,
  writeCacheEntry,
} from "../lib/github-client.js";

import {
  REPO_OWNER,
  REPO_NAME,
  RELEASES_FALLBACK_URL,
  RELEASES_LIST_URL,
  RELEASES_API_URL,
  RELEASE_CACHE_KEY,
  RELEASE_CACHE_TTL_MS,
  RELEASE_FETCH_TIMEOUT_MS,
  SAFE_DMG_ASSET_NAME_RE,
  isSafeDmgAssetName,
  isTrustedDownloadUrl,
  sanitizeVersion,
  resolveLatestRelease,
  formatBytes,
  readCachedRelease,
  writeCachedRelease,
  formatReleasePresentation,
} from "../lib/release-resolver.js";

import {
  REPO_API_URL,
  REPO_STATS_CACHE_KEY,
  REPO_STATS_CACHE_TTL_MS,
  resolveRepoStats,
  readCachedRepoStats,
  writeCachedRepoStats,
} from "../lib/repo-stats.js";

import { initCopyButtons, initLatestRelease, initRepoStars } from "../app.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const docsDir = path.resolve(__dirname, "..");
const repoRoot = path.resolve(docsDir, "..");

const indexHtml = fs.readFileSync(path.join(docsDir, "index.html"), "utf8");
const stylesCss = fs.readFileSync(path.join(docsDir, "styles.css"), "utf8");
const appJs = fs.readFileSync(path.join(docsDir, "app.js"), "utf8");

function createMemoryStorage() {
  const backing = new Map();
  return {
    backing,
    getItem: (key) => (backing.has(key) ? backing.get(key) : null),
    setItem: (key, value) => backing.set(key, String(value)),
    removeItem: (key) => backing.delete(key),
  };
}

function createClassList(initial = []) {
  const classes = new Set(initial);
  return {
    contains: (name) => classes.has(name),
    add: (name) => classes.add(name),
    remove: (name) => classes.delete(name),
    toggle: (name, force) => {
      const shouldAdd = force === undefined ? !classes.has(name) : Boolean(force);
      if (shouldAdd) {
        classes.add(name);
      } else {
        classes.delete(name);
      }
      return shouldAdd;
    },
  };
}

function createEventTarget() {
  const listeners = new Map();
  return {
    addEventListener(type, fn) {
      if (!listeners.has(type)) {
        listeners.set(type, []);
      }
      listeners.get(type).push(fn);
    },
    async dispatch(type, event = {}) {
      for (const fn of listeners.get(type) || []) {
        await fn(event);
      }
    },
  };
}

function createTimerMock() {
  let nextId = 1;
  const active = new Map();
  return {
    active,
    setTimeout(fn, ms) {
      const id = nextId++;
      active.set(id, { fn, ms });
      return id;
    },
    clearTimeout(id) {
      active.delete(id);
    },
    flushAll() {
      const entries = Array.from(active.entries());
      active.clear();
      for (const [, entry] of entries) {
        entry.fn();
      }
    },
  };
}

function createValidReleasePayload(overrides = {}) {
  return {
    tag_name: "v1.2.0",
    draft: false,
    prerelease: false,
    body: "Long release notes body that should not be cached",
    author: { login: "tsndr", avatar_url: "https://avatars.githubusercontent.com/u/1" },
    html_url: "https://github.com/tsndr/mac-launcher/releases/tag/v1.2.0",
    assets: [
      {
        name: "MacLauncher-1.2.0.dmg",
        size: 4404019,
        browser_download_url:
          "https://github.com/tsndr/mac-launcher/releases/download/v1.2.0/MacLauncher-1.2.0.dmg",
      },
    ],
    ...overrides,
  };
}

test("core site files exist and are non-empty", () => {
  assert.ok(indexHtml.length > 1000, "index.html should contain full page markup");
  assert.ok(stylesCss.length > 1000, "styles.css should contain page styles");
  assert.ok(appJs.length > 500, "app.js should contain interactive launcher logic");
  assert.ok(fs.existsSync(path.join(docsDir, ".nojekyll")), ".nojekyll should exist");
});

test("all local assets referenced in README.md exist", () => {
  const readme = fs.readFileSync(path.join(repoRoot, "README.md"), "utf8");
  const matches = [...readme.matchAll(/(?:src|srcset)="(docs\/assets\/[^"]+)"/g)];
  assert.ok(matches.length > 0, "README.md should reference docs/assets screenshots");
  for (const [, relPath] of matches) {
    const fullPath = path.join(repoRoot, relPath);
    assert.ok(fs.existsSync(fullPath), `missing README asset: ${relPath}`);
  }
});

test("no SVG illustrations remain in docs/assets", () => {
  const assets = fs.readdirSync(path.join(docsDir, "assets"));
  const svgs = assets.filter((name) => name.endsWith(".svg"));
  assert.deepEqual(svgs, [], "docs/assets should only contain screenshots and app icons");
});

test("index.html includes required interactive IDs and download hooks used by app.js", () => {
  const requiredIds = [
    "theme-toggle",
    "hero-shot-dark",
    "hero-shot-light",
    "demo-input",
    "demo-clear",
    "demo-results",
    "demo-empty",
    "demo-divider-top",
    "demo-divider-bottom",
    "demo-footer",
    "demo-toast",
    "install-download-text",
    "release-meta",
  ];
  for (const id of requiredIds) {
    assert.ok(indexHtml.includes(`id="${id}"`), `missing element id="${id}" in index.html`);
  }

  for (const attr of [
    "data-download-link",
    "data-release-version",
    "data-release-notes-link",
    "data-checksum-code",
    "data-checksum-copy",
    "data-star-count",
    "data-star-count-value",
    "data-star-count-unit",
    "data-live-status",
  ]) {
    assert.ok(indexHtml.includes(attr), `missing ${attr} hook in index.html`);
  }
});

test("github-client storage selection prefers localStorage and falls back to sessionStorage", () => {
  const local = createMemoryStorage();
  const session = createMemoryStorage();

  assert.equal(getCacheStorage({ localStorage: local, sessionStorage: session }), local);

  const throwingLocal = {
    getItem() {
      throw new Error("denied");
    },
    setItem() {
      throw new Error("denied");
    },
  };
  assert.equal(getCacheStorage({ localStorage: throwingLocal, sessionStorage: session }), session);

  const throwingWindow = {
    get localStorage() {
      throw new Error("SecurityError");
    },
    get sessionStorage() {
      throw new Error("SecurityError");
    },
  };
  assert.equal(getCacheStorage(throwingWindow), null);
  assert.equal(getCacheStorage(null), null);
});

test("github-client rate-limit header parsing, backoff recording, and timeout aborts", async () => {
  const t0 = 1_700_000_000_000;

  assert.equal(parseRateLimitBackoffMs({ "Retry-After": "120" }, t0), 120_000);
  const futureHttpDate = new Date(t0 + 90_000).toUTCString();
  assert.equal(parseRateLimitBackoffMs({ "retry-after": futureHttpDate }, t0), 90_000);

  const resetEpochSec = Math.floor((t0 + 300_000) / 1000);
  assert.equal(
    parseRateLimitBackoffMs(new Headers({ "X-RateLimit-Reset": String(resetEpochSec) }), t0),
    300_000,
  );

  assert.equal(
    parseRateLimitBackoffMs({ "Retry-After": "999999" }, t0),
    MAX_RATE_LIMIT_BACKOFF_MS,
  );
  assert.equal(parseRateLimitBackoffMs(null, t0), DEFAULT_RATE_LIMIT_BACKOFF_MS);
  assert.equal(parseRateLimitBackoffMs({ "Retry-After": "invalid" }, t0), DEFAULT_RATE_LIMIT_BACKOFF_MS);

  const storage = createMemoryStorage();
  assert.equal(isRateLimited(storage, t0), false);
  assert.equal(recordRateLimit(storage, 60_000, t0), true);
  assert.ok(storage.backing.has(RATE_LIMIT_STORAGE_KEY));
  assert.equal(isRateLimited(storage, t0 + 59_999), true);
  assert.equal(isRateLimited(storage, t0 + 60_000), false);

  writeCacheEntry(storage, "k", { n: 1 }, t0);
  const fresh = readCacheEntry(storage, "k", (v) => v, { now: t0 + 1000 });
  assert.equal(fresh.isFresh, true);
  const stale = readCacheEntry(storage, "k", (v) => v, {
    now: t0 + DEFAULT_CACHE_TTL_MS + 1000,
  });
  assert.equal(stale.isFresh, false);
  const expired = readCacheEntry(storage, "k", (v) => v, {
    now: t0 + DEFAULT_STALE_TTL_MS,
  });
  assert.equal(expired, null);

  const timers = createTimerMock();
  let aborted = false;
  const resultPromise = fetchJsonWithTimeout("https://api.github.com/test", {
    timeoutMs: 500,
    setTimeoutImpl: timers.setTimeout,
    clearTimeoutImpl: timers.clearTimeout,
    fetchImpl: (_url, opts) =>
      new Promise((_resolve, reject) => {
        opts.signal.addEventListener("abort", () => {
          aborted = true;
          reject(new Error("AbortError"));
        });
      }),
  });
  timers.flushAll();
  const result = await resultPromise;
  assert.equal(aborted, true);
  assert.equal(result.ok, false);
  assert.equal(result.status, 0);
  assert.equal(timers.active.size, 0);
});

test("release-resolver constants, strict URL validation, and asset filename validation", () => {
  assert.equal(REPO_OWNER, "tsndr");
  assert.equal(REPO_NAME, "mac-launcher");
  assert.equal(RELEASES_FALLBACK_URL, "https://github.com/tsndr/mac-launcher/releases/latest");
  assert.equal(
    RELEASES_API_URL,
    "https://api.github.com/repos/tsndr/mac-launcher/releases/latest",
  );

  assert.equal(
    isTrustedDownloadUrl(
      "https://github.com/tsndr/mac-launcher/releases/download/v1.0.0/MacLauncher-1.0.0.dmg",
    ),
    true,
  );
  assert.equal(
    isTrustedDownloadUrl(
      "https://github.com/TSNDR/MAC-LAUNCHER/releases/download/v1.0.0/MacLauncher.dmg",
      "download",
    ),
    true,
  );
  assert.equal(isTrustedDownloadUrl(RELEASES_FALLBACK_URL, "release"), true);
  assert.equal(isTrustedDownloadUrl(RELEASES_LIST_URL, "release"), true);
  assert.equal(
    isTrustedDownloadUrl("https://github.com/tsndr/mac-launcher/releases/tag/v1.2.0", "release"),
    true,
  );

  assert.equal(isTrustedDownloadUrl(RELEASES_FALLBACK_URL, "download"), false);
  assert.equal(
    isTrustedDownloadUrl(
      "https://github.com/tsndr/mac-launcher/releases/download/v1.0.0/MacLauncher-1.0.0.dmg",
      "release",
    ),
    false,
  );

  const rejectedUrls = [
    "http://github.com/tsndr/mac-launcher/releases/download/v1.0.0/MacLauncher.dmg",
    "https://evil.github.com/tsndr/mac-launcher/releases/download/v1.0.0/MacLauncher.dmg",
    "https://github.com.evil.com/tsndr/mac-launcher/releases/download/v1.0.0/MacLauncher.dmg",
    "https://github.com/other/mac-launcher/releases/download/v1.0.0/MacLauncher.dmg",
    "https://github.com/tsndr/Maskerade/releases/download/v1.0.0/MacLauncher.dmg",
    "https://user:pass@github.com/tsndr/mac-launcher/releases/download/v1.0.0/MacLauncher.dmg",
    "https://github.com/tsndr/mac-launcher/releases/download/v1.0.0/../v1.0.0/MacLauncher.dmg",
    "https://github.com/tsndr/mac-launcher/releases/download/%2e%2e/MacLauncher.dmg",
    "https://github.com/tsndr/mac-launcher/releases/download/v1.0.0/MacLauncher.dmg?raw=1",
    "https://github.com/tsndr/mac-launcher/releases/download/v1.0.0/MacLauncher.dmg?",
    "https://github.com/tsndr/mac-launcher/releases/download/v1.0.0/MacLauncher.dmg#frag",
    "https://github.com/tsndr/mac-launcher/releases/download/v1.0.0/MacLauncher.dmg#",
    "https://github.com/tsndr/mac-launcher/releases/",
    "https://github.com/tsndr/mac-launcher/releases/latest/",
    "https://github.com/tsndr/mac-launcher/releases//latest",
    "https://github.com/tsndr/mac-launcher/releases/edit/v1.0.0",
    "https://github.com/tsndr/mac-launcher/releases/tag/v1.0.0/extra",
    "https://github.com/tsndr/mac-launcher/releases/download/v1.0.0",
    "https://github.com/tsndr/mac-launcher/releases/download/v1.0.0/-evil.dmg",
    "javascript:alert(1)",
    "",
    null,
  ];
  for (const url of rejectedUrls) {
    assert.equal(isTrustedDownloadUrl(url), false, `Expected URL to be rejected: ${url}`);
  }

  assert.equal(SAFE_DMG_ASSET_NAME_RE.test("MacLauncher-1.0.0.dmg"), true);
  assert.equal(isSafeDmgAssetName("MacLauncher-1.0.0.dmg"), true);
  assert.equal(isSafeDmgAssetName("MacLauncher_1.2.3.DMG"), true);
  for (const badName of [
    "-MacLauncher-1.0.0.dmg",
    "--version.dmg",
    ".hidden.dmg",
    "MacLauncher 1.0.0.dmg",
    "MacLauncher;rm.dmg",
    "MacLauncher$(id).dmg",
    "foo..bar.dmg",
    "dir/MacLauncher.dmg",
    "MacLauncher-1.0.0.zip",
    "",
    null,
  ]) {
    assert.equal(isSafeDmgAssetName(badName), false, `Expected asset name to be rejected: ${badName}`);
  }
});

test("sanitizeVersion normalizes valid semver tags and rejects invalid tags", () => {
  assert.equal(sanitizeVersion("v1.0.0"), "v1.0.0");
  assert.equal(sanitizeVersion("1.2.3"), "v1.2.3");
  assert.equal(sanitizeVersion("  v1.2.3-beta.1  "), "v1.2.3-beta.1");
  assert.equal(sanitizeVersion("2.0.0-rc.1+build.42"), "v2.0.0-rc.1+build.42");

  for (const invalid of ["v1.0", "v01.2.3", "latest", "v1.0.0<script>", "", null, 123]) {
    assert.equal(sanitizeVersion(invalid), null);
  }
});

test("resolveLatestRelease resolves trusted DMG asset and rejects unsafe assets, drafts, and malformed payloads", () => {
  const payload = createValidReleasePayload({
    assets: [
      {
        name: "MacLauncher-1.2.0.dmg.sha256",
        size: 92,
        browser_download_url:
          "https://github.com/tsndr/mac-launcher/releases/download/v1.2.0/MacLauncher-1.2.0.dmg.sha256",
      },
      {
        name: "-evil-flag.dmg",
        size: 1000,
        browser_download_url:
          "https://github.com/tsndr/mac-launcher/releases/download/v1.2.0/-evil-flag.dmg",
      },
      {
        name: "MacLauncher-1.2.0.dmg",
        size: 4404019,
        browser_download_url:
          "https://github.com/tsndr/mac-launcher/releases/download/v1.2.0/MacLauncher-1.2.0.dmg",
      },
    ],
  });

  assert.deepEqual(resolveLatestRelease(payload), {
    version: "v1.2.0",
    downloadUrl:
      "https://github.com/tsndr/mac-launcher/releases/download/v1.2.0/MacLauncher-1.2.0.dmg",
    releaseUrl: "https://github.com/tsndr/mac-launcher/releases/tag/v1.2.0",
    assetName: "MacLauncher-1.2.0.dmg",
    sizeBytes: 4404019,
    isDirectDownload: true,
  });

  const untrustedPayload = createValidReleasePayload({
    html_url: "https://evil.example.com/release",
    assets: [
      {
        name: "MacLauncher-1.2.0.dmg",
        size: 4404019,
        browser_download_url: "https://evil.example.com/MacLauncher-1.2.0.dmg",
      },
      {
        name: "MacLauncher-js.dmg",
        size: 1000,
        browser_download_url: "javascript:alert(1)",
      },
    ],
  });
  assert.deepEqual(resolveLatestRelease(untrustedPayload), {
    version: "v1.2.0",
    downloadUrl: RELEASES_FALLBACK_URL,
    releaseUrl: RELEASES_FALLBACK_URL,
    assetName: null,
    sizeBytes: null,
    isDirectDownload: false,
  });

  const draft = resolveLatestRelease(createValidReleasePayload({ draft: true }));
  const prerelease = resolveLatestRelease(createValidReleasePayload({ prerelease: true }));
  for (const rejected of [draft, prerelease, resolveLatestRelease(null), resolveLatestRelease({})]) {
    assert.deepEqual(rejected, {
      version: null,
      downloadUrl: RELEASES_FALLBACK_URL,
      releaseUrl: RELEASES_FALLBACK_URL,
      assetName: null,
      sizeBytes: null,
      isDirectDownload: false,
    });
  }
});

test("formatBytes and formatReleasePresentation format values cleanly", () => {
  assert.equal(formatBytes(512), "512 B");
  assert.equal(formatBytes(1536), "1.5 KB");
  assert.equal(formatBytes(4404019), "4.2 MB");
  assert.equal(formatBytes(1073741824), "1.0 GB");
  for (const invalid of [0, -100, NaN, Infinity, "4096", null]) {
    assert.equal(formatBytes(invalid), null);
  }

  assert.deepEqual(
    formatReleasePresentation({
      version: "v1.0.0",
      downloadUrl:
        "https://github.com/tsndr/mac-launcher/releases/download/v1.0.0/MacLauncher-1.0.0.dmg",
      releaseUrl: "https://github.com/tsndr/mac-launcher/releases/tag/v1.0.0",
      assetName: "MacLauncher-1.0.0.dmg",
      sizeBytes: 4404019,
      isDirectDownload: true,
    }),
    {
      installButtonLabel: "Download DMG",
      metaText: "v1.0.0 · 4.2 MB · Universal DMG · macOS 26.0+",
      notesUrl: "https://github.com/tsndr/mac-launcher/releases/tag/v1.0.0",
      notesLabel: "Release notes",
    },
  );

  assert.deepEqual(
    formatReleasePresentation({
      version: null,
      downloadUrl: RELEASES_FALLBACK_URL,
      releaseUrl: RELEASES_FALLBACK_URL,
      assetName: null,
      sizeBytes: null,
      isDirectDownload: false,
    }),
    {
      installButtonLabel: "View on GitHub Releases",
      metaText: "GitHub Releases · macOS 26.0+",
      notesUrl: RELEASES_LIST_URL,
      notesLabel: "All releases",
    },
  );
});

test("release cache stores only minimal sanitized fields, enforces TTL/stale window, and re-validates on read", () => {
  assert.equal(RELEASE_CACHE_TTL_MS, 10 * 60 * 1000);
  assert.equal(RELEASE_FETCH_TIMEOUT_MS, 6000);

  const storage = createMemoryStorage();
  const payload = createValidReleasePayload();
  const t0 = 1_700_000_000_000;

  assert.equal(writeCachedRelease(storage, payload, t0), true);
  const rawStored = storage.getItem(RELEASE_CACHE_KEY);
  assert.ok(rawStored);
  assert.doesNotMatch(rawStored, /Long release notes body/);
  assert.doesNotMatch(rawStored, /avatar_url/);

  const parsedStored = JSON.parse(rawStored);
  assert.deepEqual(Object.keys(parsedStored.data).sort(), [
    "assetName",
    "downloadUrl",
    "isDirectDownload",
    "releaseUrl",
    "sizeBytes",
    "version",
  ]);

  const fresh = readCachedRelease(storage, t0 + 60_000);
  assert.equal(fresh.version, "v1.2.0");
  assert.equal(fresh.isDirectDownload, true);

  assert.equal(readCachedRelease(storage, t0 + RELEASE_CACHE_TTL_MS), null);
  assert.equal(
    readCachedRelease(storage, t0 + RELEASE_CACHE_TTL_MS, RELEASE_CACHE_TTL_MS, { allowStale: true })
      .version,
    "v1.2.0",
  );
  assert.equal(readCachedRelease(storage, t0 - 1), null);

  storage.setItem(
    RELEASE_CACHE_KEY,
    JSON.stringify({
      fetchedAt: t0,
      data: {
        version: null,
        downloadUrl: "https://evil.example.com/bad.dmg",
        releaseUrl: "https://evil.example.com/release",
        assetName: "bad.dmg",
        sizeBytes: 100,
        isDirectDownload: true,
      },
    }),
  );
  assert.equal(readCachedRelease(storage, t0 + 1000), null);
});

test("initCopyButtons handles success, failure, unavailable clipboard, live announcements, and timer reset", async () => {
  function makeButton(copyText) {
    const target = createEventTarget();
    return {
      ...target,
      textContent: "Copy",
      dataset: { copy: copyText },
      classList: createClassList(),
    };
  }

  {
    const btn = makeButton("shasum -a 256 -c -- MacLauncher-1.2.0.dmg.sha256");
    const liveRegion = { textContent: "" };
    const timers = createTimerMock();
    const written = [];

    initCopyButtons({
      document: {
        querySelector: (sel) => (sel === "[data-live-status]" ? liveRegion : null),
        querySelectorAll: (sel) => (sel === "[data-copy]" ? [btn] : []),
      },
      navigator: {
        clipboard: {
          async writeText(text) {
            written.push(text);
          },
        },
      },
      setTimeout: timers.setTimeout,
      clearTimeout: timers.clearTimeout,
    });

    await btn.dispatch("click");
    assert.deepEqual(written, ["shasum -a 256 -c -- MacLauncher-1.2.0.dmg.sha256"]);
    assert.equal(btn.textContent, "Copied");
    assert.equal(btn.classList.contains("is-copied"), true);
    assert.equal(liveRegion.textContent, "Copied to clipboard");
    assert.equal(timers.active.size, 1);

    const firstTimerId = Array.from(timers.active.keys())[0];
    await btn.dispatch("click");
    assert.equal(timers.active.has(firstTimerId), false, "Prior reset timer should be cleared");
    assert.equal(timers.active.size, 1);

    timers.flushAll();
    assert.equal(btn.textContent, "Copy");
    assert.equal(btn.classList.contains("is-copied"), false);
  }

  {
    const btn = makeButton("cmd");
    const liveRegion = { textContent: "" };
    const timers = createTimerMock();

    initCopyButtons({
      document: {
        querySelector: () => liveRegion,
        querySelectorAll: () => [btn],
      },
      navigator: {
        clipboard: {
          async writeText() {
            throw new Error("NotAllowedError");
          },
        },
      },
      setTimeout: timers.setTimeout,
      clearTimeout: timers.clearTimeout,
    });

    await btn.dispatch("click");
    assert.equal(btn.textContent, "Failed");
    assert.equal(btn.classList.contains("is-copied"), false);
    assert.equal(liveRegion.textContent, "Copy failed");
    timers.flushAll();
    assert.equal(btn.textContent, "Copy");
  }

  {
    const btn = makeButton("cmd");
    const liveRegion = { textContent: "" };
    const timers = createTimerMock();

    initCopyButtons({
      document: {
        querySelector: () => liveRegion,
        querySelectorAll: () => [btn],
      },
      navigator: {},
      setTimeout: timers.setTimeout,
      clearTimeout: timers.clearTimeout,
    });

    await btn.dispatch("click");
    assert.equal(btn.textContent, "Unavailable");
    assert.equal(liveRegion.textContent, "Clipboard unavailable");
    timers.flushAll();
    assert.equal(btn.textContent, "Copy");
  }
});

test("initLatestRelease handles cache hit, fetch success, stale fallback, 403/429 backoff, timeout abort, malformed 200, and filename validation", async () => {
  function createReleaseDom() {
    const downloadLinks = [
      { href: RELEASES_FALLBACK_URL },
      { href: RELEASES_FALLBACK_URL },
      { href: RELEASES_FALLBACK_URL },
    ];
    const versionBadges = [
      { textContent: "", hidden: true },
      { textContent: "", hidden: true },
    ];
    const installDownloadText = { textContent: "Download for macOS" };
    const releaseMeta = { textContent: "GitHub Releases · macOS 26.0+" };
    const releaseNotesLink = { href: RELEASES_LIST_URL, textContent: "All releases" };
    const checksumCode = { textContent: "shasum -a 256 -c -- MacLauncher-<version>.dmg.sha256" };
    const checksumCopyBtn = {
      dataset: { copy: "shasum -a 256 -c -- MacLauncher-<version>.dmg.sha256" },
    };

    const doc = {
      querySelectorAll(sel) {
        if (sel === "[data-download-link]") return downloadLinks;
        if (sel === "[data-release-version]") return versionBadges;
        return [];
      },
      querySelector(sel) {
        if (sel === "[data-release-notes-link]") return releaseNotesLink;
        if (sel === "[data-checksum-code]") return checksumCode;
        if (sel === "[data-checksum-copy]") return checksumCopyBtn;
        return null;
      },
      getElementById(id) {
        if (id === "install-download-text") return installDownloadText;
        if (id === "release-meta") return releaseMeta;
        return null;
      },
    };
    return {
      doc,
      downloadLinks,
      versionBadges,
      installDownloadText,
      releaseMeta,
      releaseNotesLink,
      checksumCode,
      checksumCopyBtn,
    };
  }

  const t0 = 1_700_000_000_000;

  // 1. Fetch success + checksum uses `--`
  {
    const dom = createReleaseDom();
    const storage = createMemoryStorage();
    let fetchCalls = 0;
    await initLatestRelease({
      document: dom.doc,
      storage,
      now: () => t0,
      fetch: async () => {
        fetchCalls++;
        return {
          ok: true,
          status: 200,
          headers: new Headers(),
          json: async () => createValidReleasePayload(),
        };
      },
    });
    assert.equal(fetchCalls, 1);
    for (const link of dom.downloadLinks) {
      assert.equal(
        link.href,
        "https://github.com/tsndr/mac-launcher/releases/download/v1.2.0/MacLauncher-1.2.0.dmg",
      );
    }
    for (const badge of dom.versionBadges) {
      assert.equal(badge.textContent, "v1.2.0");
      assert.equal(badge.hidden, false);
    }
    assert.equal(dom.installDownloadText.textContent, "Download DMG");
    assert.equal(dom.releaseMeta.textContent, "v1.2.0 · 4.2 MB · Universal DMG · macOS 26.0+");
    assert.equal(dom.releaseNotesLink.href, "https://github.com/tsndr/mac-launcher/releases/tag/v1.2.0");
    assert.equal(dom.releaseNotesLink.textContent, "Release notes");
    assert.equal(dom.checksumCode.textContent, "shasum -a 256 -c -- MacLauncher-1.2.0.dmg.sha256");
    assert.equal(
      dom.checksumCopyBtn.dataset.copy,
      "shasum -a 256 -c -- MacLauncher-1.2.0.dmg.sha256",
    );

    // 2. Fresh cache hit does not call fetch
    const dom2 = createReleaseDom();
    await initLatestRelease({
      document: dom2.doc,
      storage,
      now: () => t0 + 60_000,
      fetch: async () => {
        fetchCalls++;
        throw new Error("should not fetch on fresh cache");
      },
    });
    assert.equal(fetchCalls, 1);
    assert.equal(dom2.versionBadges[0].textContent, "v1.2.0");

    // 3. Stale fallback when offline/network fails (within 24h)
    const dom3 = createReleaseDom();
    await initLatestRelease({
      document: dom3.doc,
      storage,
      now: () => t0 + RELEASE_CACHE_TTL_MS + 60_000,
      fetch: async () => {
        fetchCalls++;
        throw new Error("Network offline");
      },
    });
    assert.equal(fetchCalls, 2);
    assert.equal(dom3.versionBadges[0].textContent, "v1.2.0");
    assert.equal(dom3.installDownloadText.textContent, "Download DMG");
  }

  // 4. 403 / 429 rate-limit backoff records backoff and skips network during backoff window
  {
    const dom = createReleaseDom();
    const storage = createMemoryStorage();
    writeCachedRelease(storage, createValidReleasePayload({ tag_name: "v1.1.0" }), t0);

    let fetchCalls = 0;
    const tStale = t0 + RELEASE_CACHE_TTL_MS + 5000;
    await initLatestRelease({
      document: dom.doc,
      storage,
      now: () => tStale,
      fetch: async () => {
        fetchCalls++;
        return {
          ok: false,
          status: 429,
          headers: new Headers({ "Retry-After": "180" }),
        };
      },
    });
    assert.equal(fetchCalls, 1);
    assert.equal(dom.versionBadges[0].textContent, "v1.1.0");

    const dom2 = createReleaseDom();
    await initLatestRelease({
      document: dom2.doc,
      storage,
      now: () => tStale + 30_000,
      fetch: async () => {
        fetchCalls++;
        throw new Error("should be skipped during backoff");
      },
    });
    assert.equal(fetchCalls, 1);
    assert.equal(dom2.versionBadges[0].textContent, "v1.1.0");

    const storage403 = createMemoryStorage();
    let calls403 = 0;
    const resetEpoch = Math.floor((t0 + 240_000) / 1000);
    const res403 = await initLatestRelease({
      document: createReleaseDom().doc,
      storage: storage403,
      now: () => t0,
      fetch: async () => {
        calls403++;
        return {
          ok: false,
          status: 403,
          headers: new Headers({ "X-RateLimit-Reset": String(resetEpoch) }),
        };
      },
    });
    assert.equal(res403, null);
    assert.equal(calls403, 1);
    await initLatestRelease({
      document: createReleaseDom().doc,
      storage: storage403,
      now: () => t0 + 60_000,
      fetch: async () => {
        calls403++;
        throw new Error("should skip fetch during 403 backoff");
      },
    });
    assert.equal(calls403, 1);
  }

  // 5. Timeout abort preserves static fallback
  {
    const dom = createReleaseDom();
    const storage = createMemoryStorage();
    const timers = createTimerMock();
    let aborted = false;

    const p = initLatestRelease({
      document: dom.doc,
      storage,
      now: () => t0,
      timeoutMs: 100,
      setTimeout: timers.setTimeout,
      clearTimeout: timers.clearTimeout,
      fetch: (_url, opts) =>
        new Promise((_resolve, reject) => {
          opts.signal.addEventListener("abort", () => {
            aborted = true;
            reject(new Error("AbortError"));
          });
        }),
    });
    timers.flushAll();
    const res = await p;
    assert.equal(aborted, true);
    assert.equal(res, null);
    assert.equal(dom.installDownloadText.textContent, "Download for macOS");
  }

  // 6. Malformed or draft 200 payload does not clobber static download button label
  {
    for (const badPayload of [{}, { draft: true, tag_name: "v2.0.0" }, { tag_name: "invalid" }]) {
      const dom = createReleaseDom();
      const storage = createMemoryStorage();
      const res = await initLatestRelease({
        document: dom.doc,
        storage,
        now: () => t0,
        fetch: async () => ({
          ok: true,
          status: 200,
          headers: new Headers(),
          json: async () => badPayload,
        }),
      });
      assert.equal(res, null);
      assert.equal(dom.installDownloadText.textContent, "Download for macOS");
      assert.equal(dom.downloadLinks[0].href, RELEASES_FALLBACK_URL);
      assert.equal(dom.versionBadges[0].hidden, true);
    }
  }

  // 7. Unsafe asset filename (leading dash) is rejected and does not overwrite checksum command
  {
    const dom = createReleaseDom();
    const storage = createMemoryStorage();
    await initLatestRelease({
      document: dom.doc,
      storage,
      now: () => t0,
      fetch: async () => ({
        ok: true,
        status: 200,
        headers: new Headers(),
        json: async () =>
          createValidReleasePayload({
            assets: [
              {
                name: "-evil.dmg",
                size: 1234,
                browser_download_url:
                  "https://github.com/tsndr/mac-launcher/releases/download/v1.2.0/-evil.dmg",
              },
            ],
          }),
      }),
    });
    assert.equal(
      dom.checksumCode.textContent,
      "shasum -a 256 -c -- MacLauncher-<version>.dmg.sha256",
    );
    assert.equal(dom.installDownloadText.textContent, "View on GitHub Releases");
  }
});

test("repo-stats validates payloads and caches minimal sanitized stats", () => {
  assert.equal(REPO_API_URL, "https://api.github.com/repos/tsndr/mac-launcher");
  assert.equal(REPO_STATS_CACHE_TTL_MS, 10 * 60 * 1000);

  assert.deepEqual(resolveRepoStats({ stargazers_count: 0 }), { stars: 0 });
  assert.deepEqual(resolveRepoStats({ stargazers_count: 42 }), { stars: 42 });
  for (const invalid of [null, undefined, [], {}, { stargazers_count: -1 }, { stargazers_count: 1.5 }]) {
    assert.equal(resolveRepoStats(invalid), null);
  }

  const storage = createMemoryStorage();
  const t0 = 1_700_000_000_000;
  assert.equal(
    writeCachedRepoStats(storage, { stargazers_count: 33, description: "Extra raw field" }, t0),
    true,
  );
  const rawStored = storage.getItem(REPO_STATS_CACHE_KEY);
  assert.doesNotMatch(rawStored, /Extra raw field/);
  assert.deepEqual(JSON.parse(rawStored).data, { stars: 33 });
  assert.deepEqual(readCachedRepoStats(storage, t0 + 60_000), { stars: 33 });
  assert.equal(readCachedRepoStats(storage, t0 + REPO_STATS_CACHE_TTL_MS), null);
});

test("initRepoStars hides 0 stars, formats singular/plural counts, and caches results", async () => {
  function createStarsDom() {
    const badges = [0, 1].map(() => {
      const valueEl = { textContent: "" };
      const unitEl = { textContent: " stars" };
      return {
        hidden: true,
        textContent: "",
        valueEl,
        unitEl,
        querySelector(sel) {
          if (sel === "[data-star-count-value]") return valueEl;
          if (sel === "[data-star-count-unit]") return unitEl;
          return null;
        },
      };
    });
    const doc = {
      querySelectorAll: (sel) => (sel === "[data-star-count]" ? badges : []),
    };
    return { doc, badges };
  }

  const t0 = 1_700_000_000_000;

  // 0 stars keeps badge hidden
  {
    const dom = createStarsDom();
    const storage = createMemoryStorage();
    await initRepoStars({
      document: dom.doc,
      storage,
      now: () => t0,
      fetch: async () => ({
        ok: true,
        status: 200,
        headers: new Headers(),
        json: async () => ({ stargazers_count: 0 }),
      }),
    });
    assert.equal(dom.badges[0].hidden, true);
    assert.equal(dom.badges[1].hidden, true);
  }

  // 1 star uses singular unit
  {
    const dom = createStarsDom();
    const storage = createMemoryStorage();
    await initRepoStars({
      document: dom.doc,
      storage,
      now: () => t0,
      fetch: async () => ({
        ok: true,
        status: 200,
        headers: new Headers(),
        json: async () => ({ stargazers_count: 1 }),
      }),
    });
    assert.equal(dom.badges[0].hidden, false);
    assert.equal(dom.badges[0].valueEl.textContent, "1");
    assert.equal(dom.badges[0].unitEl.textContent, " star");
  }

  // >1 stars formats locale count and fresh cache hit skips network
  {
    const dom = createStarsDom();
    const storage = createMemoryStorage();
    let fetchCalls = 0;
    await initRepoStars({
      document: dom.doc,
      storage,
      now: () => t0,
      fetch: async () => {
        fetchCalls++;
        return {
          ok: true,
          status: 200,
          headers: new Headers(),
          json: async () => ({ stargazers_count: 1200 }),
        };
      },
    });
    assert.equal(fetchCalls, 1);
    for (const badge of dom.badges) {
      assert.equal(badge.hidden, false);
      assert.equal(badge.valueEl.textContent, "1,200");
      assert.equal(badge.unitEl.textContent, " stars");
    }

    const dom2 = createStarsDom();
    await initRepoStars({
      document: dom2.doc,
      storage,
      now: () => t0 + 30_000,
      fetch: async () => {
        fetchCalls++;
        throw new Error("should use cache");
      },
    });
    assert.equal(fetchCalls, 1);
    assert.equal(dom2.badges[0].valueEl.textContent, "1,200");
  }
});

test("site static security, integrity, and accessibility checks", () => {
  const localRefs = new Set();
  const refPattern = /(?:src|href|srcset)\s*=\s*["']([^"']+)["']/gi;
  for (const match of indexHtml.matchAll(refPattern)) {
    const rawValue = match[1];
    for (const part of rawValue.split(",")) {
      const candidate = part.trim().split(/\s+/)[0];
      if (
        !candidate ||
        candidate.startsWith("#") ||
        candidate.startsWith("http://") ||
        candidate.startsWith("https://") ||
        candidate.startsWith("//") ||
        candidate.startsWith("mailto:") ||
        candidate.startsWith("data:")
      ) {
        continue;
      }
      localRefs.add(candidate.replace(/^\.\//, "").split(/[?#]/, 1)[0]);
    }
  }
  assert.ok(localRefs.has("styles.css"), "Expected styles.css reference");
  assert.ok(localRefs.has("app.js"), "Expected app.js reference");
  assert.ok(localRefs.has("lib/github-client.js"), "Expected lib/github-client.js reference");
  assert.ok(localRefs.has("lib/release-resolver.js"), "Expected lib/release-resolver.js reference");
  assert.ok(localRefs.has("lib/repo-stats.js"), "Expected lib/repo-stats.js reference");

  for (const relPath of localRefs) {
    const resolved = path.resolve(docsDir, relPath);
    assert.ok(
      resolved.startsWith(docsDir + path.sep),
      `Local reference escapes docs directory: ${relPath}`,
    );
    assert.ok(fs.existsSync(resolved), `Missing referenced local file: ${relPath}`);
  }

  assert.match(
    indexHtml,
    /<meta\s+http-equiv="Content-Security-Policy"\s+content="default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src https:\/\/api\.github\.com; base-uri 'none'; form-action 'none';"\s*\/?>/,
    "Missing strict Content-Security-Policy meta tag",
  );
  assert.match(
    indexHtml,
    /<meta\s+name="referrer"\s+content="strict-origin-when-cross-origin"\s*\/?>/,
    "Missing referrer policy meta tag",
  );

  const inlineScripts = [...indexHtml.matchAll(/<script\b(?![^>]*\bsrc=)[^>]*>/gi)];
  assert.equal(inlineScripts.length, 0, "Inline <script> tags violate strict script-src 'self'");

  const inlineStyles = [...indexHtml.matchAll(/\sstyle\s*=\s*["']/gi)];
  assert.equal(inlineStyles.length, 0, "Inline style attributes violate strict style-src 'self'");

  const externalScripts = [...indexHtml.matchAll(/<script\b[^>]*\bsrc\s*=\s*["'](?:https?:|\/\/)/gi)];
  assert.equal(externalScripts.length, 0, "External script tags are forbidden");

  for (const match of indexHtml.matchAll(/<a\b[^>]*\btarget\s*=\s*["']_blank["'][^>]*>/gi)) {
    const tag = match[0];
    assert.match(
      tag,
      /\brel\s*=\s*["'][^"']*\bnoopener\b[^"']*\bnoreferrer\b[^"']*["']/i,
      `target="_blank" link missing rel="noopener noreferrer": ${tag}`,
    );
  }

  const jsFiles = [
    ...fs
      .readdirSync(docsDir)
      .filter((f) => f.endsWith(".js"))
      .map((f) => path.join(docsDir, f)),
    ...fs
      .readdirSync(path.join(docsDir, "lib"))
      .filter((f) => f.endsWith(".js"))
      .map((f) => path.join(docsDir, "lib", f)),
  ];
  assert.ok(jsFiles.length >= 4, "Expected docs/*.js and docs/lib/*.js files");
  for (const filePath of jsFiles) {
    const source = fs.readFileSync(filePath, "utf8");
    assert.doesNotMatch(
      source,
      /\b(?:innerHTML|outerHTML|insertAdjacentHTML)\b/,
      `Unsafe HTML sink found in ${path.relative(docsDir, filePath)}`,
    );
    assert.doesNotMatch(
      source,
      /\u2014/,
      `Em dash found in ${path.relative(docsDir, filePath)}`,
    );
  }

  assert.match(indexHtml, /shasum -a 256 -c -- /, "Checksum command should include -- end-of-options");
  assert.doesNotMatch(indexHtml, /\u2014/, "Em dash found in docs/index.html");
  assert.doesNotMatch(stylesCss, /\u2014/, "Em dash found in docs/styles.css");
});
