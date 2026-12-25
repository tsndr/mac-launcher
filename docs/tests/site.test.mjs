import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const docsDir = path.resolve(__dirname, "..");
const repoRoot = path.resolve(docsDir, "..");

const indexHtml = fs.readFileSync(path.join(docsDir, "index.html"), "utf8");
const stylesCss = fs.readFileSync(path.join(docsDir, "styles.css"), "utf8");
const appJs = fs.readFileSync(path.join(docsDir, "app.js"), "utf8");

test("core site files exist and are non-empty", () => {
  assert.ok(indexHtml.length > 1000, "index.html should contain full page markup");
  assert.ok(stylesCss.length > 1000, "styles.css should contain page styles");
  assert.ok(appJs.length > 500, "app.js should contain interactive launcher logic");
  assert.ok(fs.existsSync(path.join(docsDir, ".nojekyll")), ".nojekyll should exist");
});

test("all local assets referenced in docs/index.html exist", () => {
  const matches = [...indexHtml.matchAll(/(?:src|href)="(assets\/[^"]+|styles\.css|app\.js)"/g)];
  assert.ok(matches.length > 0, "index.html should reference local assets");
  for (const [, relPath] of matches) {
    const fullPath = path.join(docsDir, relPath);
    assert.ok(fs.existsSync(fullPath), `missing referenced asset: ${relPath}`);
  }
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

test("index.html includes required interactive IDs used by app.js", () => {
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
  ];
  for (const id of requiredIds) {
    assert.ok(indexHtml.includes(`id="${id}"`), `missing element id="${id}" in index.html`);
  }
});

test("app.js has valid JavaScript syntax", () => {
  assert.doesNotThrow(() => new Function(appJs));
});
