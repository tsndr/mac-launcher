import {
  DEFAULT_CACHE_TTL_MS,
  DEFAULT_FETCH_TIMEOUT_MS,
  DEFAULT_STALE_TTL_MS,
  fetchGitHubResource,
  readCacheEntry,
  writeCacheEntry,
} from "./github-client.js";
import { REPO_NAME, REPO_OWNER } from "./release-resolver.js";

export const REPO_API_URL = `https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}`;
export const REPO_STATS_CACHE_KEY = "maclauncher-repo-stats-v1";
export const REPO_STATS_CACHE_TTL_MS = DEFAULT_CACHE_TTL_MS;
export const REPO_STATS_STALE_TTL_MS = DEFAULT_STALE_TTL_MS;

export function resolveRepoStats(payload) {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    return null;
  }

  const stars = payload.stargazers_count;
  if (typeof stars !== "number" || !Number.isSafeInteger(stars) || stars < 0) {
    return null;
  }

  return { stars };
}

export function validateCachedRepoStats(data) {
  if (!data || typeof data !== "object" || Array.isArray(data)) {
    return null;
  }
  const { stars } = data;
  if (typeof stars !== "number" || !Number.isSafeInteger(stars) || stars < 0) {
    return null;
  }
  return { stars };
}

export function readCachedRepoStats(
  storage,
  now = Date.now(),
  ttlMs = REPO_STATS_CACHE_TTL_MS,
  { allowStale = false, maxStaleMs = REPO_STATS_STALE_TTL_MS } = {},
) {
  const entry = readCacheEntry(storage, REPO_STATS_CACHE_KEY, validateCachedRepoStats, {
    now,
    ttlMs,
    maxStaleMs: allowStale ? maxStaleMs : ttlMs,
  });
  return entry ? entry.value : null;
}

export function writeCachedRepoStats(storage, statsOrPayload, now = Date.now()) {
  if (!statsOrPayload || typeof statsOrPayload !== "object" || Array.isArray(statsOrPayload)) {
    return false;
  }
  const sanitized =
    "stargazers_count" in statsOrPayload
      ? resolveRepoStats(statsOrPayload)
      : validateCachedRepoStats(statsOrPayload);
  if (!sanitized) {
    return false;
  }
  return writeCacheEntry(storage, REPO_STATS_CACHE_KEY, sanitized, now);
}

export function fetchRepoStats({
  storage,
  now = () => Date.now(),
  fetchImpl = globalThis.fetch,
  setTimeoutImpl = globalThis.setTimeout,
  clearTimeoutImpl = globalThis.clearTimeout,
  AbortControllerImpl = globalThis.AbortController,
  timeoutMs = DEFAULT_FETCH_TIMEOUT_MS,
  ttlMs = REPO_STATS_CACHE_TTL_MS,
  maxStaleMs = REPO_STATS_STALE_TTL_MS,
} = {}) {
  return fetchGitHubResource({
    url: REPO_API_URL,
    cacheKey: REPO_STATS_CACHE_KEY,
    storage,
    validateCached: validateCachedRepoStats,
    parseResponse: resolveRepoStats,
    ttlMs,
    maxStaleMs,
    timeoutMs,
    now,
    fetchImpl,
    setTimeoutImpl,
    clearTimeoutImpl,
    AbortControllerImpl,
  });
}
