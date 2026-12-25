#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
RENDER_CASK="${ROOT_DIR}/scripts/render-cask.sh"
RELEASE_SCRIPT="${ROOT_DIR}/scripts/release.sh"
BG_GENERATOR="${ROOT_DIR}/scripts/generate-dmg-background.swift"
DSSTORE_GENERATOR="${ROOT_DIR}/scripts/generate-dmg-dsstore.swift"
PROJECT_YML="${ROOT_DIR}/project.yml"
INFO_PLIST="${ROOT_DIR}/MacLauncher/App/Info.plist"
MAKEFILE_PATH="${ROOT_DIR}/Makefile"

WITH_PACKAGING=0

usage() {
  cat <<'EOF'
Usage: scripts/test-release-pipeline.sh [--with-packaging]

Options:
  --with-packaging  Run end-to-end ad-hoc Universal build, DMG, and cask smoke test
  -h, --help        Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --with-packaging)
      WITH_PACKAGING=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'Unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/maclauncher-release-test.XXXXXX")"
MOUNT_DIR=""
DMG_MOUNTED=0

cleanup() {
  if [[ "$DMG_MOUNTED" -eq 1 && -n "$MOUNT_DIR" ]]; then
    hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null || hdiutil detach -force "$MOUNT_DIR" -quiet 2>/dev/null || true
    DMG_MOUNTED=0
  fi
  if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then
    rm -rf "$TMP_DIR"
  fi
}

trap 'exit 130' INT
trap 'exit 143' TERM
trap cleanup EXIT

PASS_COUNT=0
FAIL_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf 'FAIL: %s\n' "$1" >&2
  if [[ $# -ge 2 && -n "$2" ]]; then
    printf '      %s\n' "$2" >&2
  fi
}

assert_succeeds() {
  local label="$1"
  shift
  local out=""
  local rc=0
  out="$("$@" 2>&1)" || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    pass "$label"
  else
    fail "$label" "expected exit 0, got ${rc}: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-240)"
  fi
}

assert_fails() {
  local label="$1"
  shift
  local out=""
  local rc=0
  out="$("$@" 2>&1)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    pass "$label"
  else
    fail "$label" "expected non-zero exit, got 0: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-240)"
  fi
}

assert_eq() {
  local label="$1"
  local actual="$2"
  local expected="$3"
  if [[ "$actual" == "$expected" ]]; then
    pass "$label"
  else
    fail "$label" "expected '${expected}', got '${actual}'"
  fi
}

assert_file_fixed() {
  local label="$1"
  local file="$2"
  local needle="$3"
  if grep -Fq -- "$needle" "$file"; then
    pass "$label"
  else
    fail "$label" "text not found: ${needle}"
  fi
}

read_env_value() {
  local file="$1"
  local key="$2"
  awk -F= -v key="$key" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$file"
}

echo "==> Checking scripts and config contracts"
for script in "$RENDER_CASK" "$RELEASE_SCRIPT" "$BG_GENERATOR" "$DSSTORE_GENERATOR"; do
  if [[ -x "$script" ]]; then
    pass "executable: $(basename "$script")"
  else
    fail "executable: $(basename "$script")" "missing or not executable: $script"
  fi
done

assert_succeeds "bash -n scripts/release.sh" bash -n "$RELEASE_SCRIPT"
assert_succeeds "bash -n scripts/render-cask.sh" bash -n "$RENDER_CASK"

assert_file_fixed "project.yml defines MARKETING_VERSION" "$PROJECT_YML" 'MARKETING_VERSION: "0.0.0"'
assert_file_fixed "project.yml defines CURRENT_PROJECT_VERSION" "$PROJECT_YML" 'CURRENT_PROJECT_VERSION: "1"'
assert_file_fixed "Info.plist uses MARKETING_VERSION" "$INFO_PLIST" '$(MARKETING_VERSION)'
assert_file_fixed "Info.plist uses CURRENT_PROJECT_VERSION" "$INFO_PLIST" '$(CURRENT_PROJECT_VERSION)'
assert_file_fixed "Makefile exposes package target" "$MAKEFILE_PATH" 'package:'
assert_file_fixed "Makefile exposes test-release target" "$MAKEFILE_PATH" 'test-release:'

echo "==> Testing render-cask.sh"
VALID_SHA="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
CASK_OUT="${TMP_DIR}/mac-launcher.rb"
assert_succeeds "render-cask.sh accepts valid version and sha256" bash -c "\"$RENDER_CASK\" 1.2.3 \"$VALID_SHA\" > \"$CASK_OUT\""
assert_succeeds "rendered cask passes ruby -c" ruby -c "$CASK_OUT"
assert_file_fixed "rendered cask defines mac-launcher token" "$CASK_OUT" 'cask "mac-launcher" do'
assert_file_fixed "rendered cask uses expected GitHub release URL" "$CASK_OUT" 'https://github.com/tsndr/mac-launcher/releases/download/v#{version}/MacLauncher-#{version}.dmg'
assert_file_fixed "rendered cask targets MacLauncher.app" "$CASK_OUT" 'app "MacLauncher.app"'
assert_file_fixed "rendered cask uses com.tsndr.MacLauncher" "$CASK_OUT" 'com.tsndr.MacLauncher'

CASK_V_OUT="${TMP_DIR}/mac-launcher-v.rb"
assert_succeeds "render-cask.sh strips optional leading v" bash -c "\"$RENDER_CASK\" v1.2.3 \"$VALID_SHA\" > \"$CASK_V_OUT\""
assert_eq "v-prefixed and bare version render identically" "$(cat "$CASK_V_OUT")" "$(cat "$CASK_OUT")"

assert_fails "render-cask.sh rejects invalid version" "$RENDER_CASK" "1.2" "$VALID_SHA"
assert_fails "render-cask.sh rejects uppercase sha256" "$RENDER_CASK" "1.2.3" "$(printf '%s' "$VALID_SHA" | tr 'a-f' 'A-F')"
assert_fails "render-cask.sh rejects short sha256" "$RENDER_CASK" "1.2.3" "abcd"

echo "==> Testing release.sh argument validation"
assert_succeeds "release.sh --help exits 0" "$RELEASE_SCRIPT" --help
assert_fails "release.sh rejects unknown flag" "$RELEASE_SCRIPT" --definitely-unknown
assert_fails "release.sh rejects invalid semver" "$RELEASE_SCRIPT" --version "1.2" --allow-adhoc --skip-notarize --skip-tests
assert_fails "release.sh rejects non-positive build number" "$RELEASE_SCRIPT" --build-number "0" --allow-adhoc --skip-notarize --skip-tests
assert_fails "release.sh refuses ad-hoc without --allow-adhoc" env -u DEVELOPER_ID_APPLICATION "$RELEASE_SCRIPT" --skip-notarize --skip-tests
assert_fails "release.sh rejects missing keychain file" "$RELEASE_SCRIPT" --keychain "${TMP_DIR}/missing.keychain-db" --allow-adhoc --skip-notarize --skip-tests

echo "==> Testing DMG background and .DS_Store generators"
MODULE_CACHE="${TMP_DIR}/swift-module-cache"
mkdir -p "$MODULE_CACHE"
BG_TIFF="${TMP_DIR}/background.tiff"
assert_succeeds "generate-dmg-background.swift --help" swift -module-cache-path "$MODULE_CACHE" "$BG_GENERATOR" --help
assert_succeeds "generate-dmg-background.swift renders HiDPI TIFF" swift -module-cache-path "$MODULE_CACHE" "$BG_GENERATOR" --output "$BG_TIFF"
if [[ -s "$BG_TIFF" ]]; then
  pass "background.tiff is non-empty"
else
  fail "background.tiff is non-empty" "missing or empty: $BG_TIFF"
fi

FAKE_MOUNT="${TMP_DIR}/fake-mount"
mkdir -p "${FAKE_MOUNT}/.background"
cp "$BG_TIFF" "${FAKE_MOUNT}/.background/background.tiff"
assert_succeeds "generate-dmg-dsstore.swift --help" swift -module-cache-path "$MODULE_CACHE" "$DSSTORE_GENERATOR" --help
assert_succeeds "generate-dmg-dsstore.swift writes .DS_Store" swift -module-cache-path "$MODULE_CACHE" "$DSSTORE_GENERATOR" \
  --mount-point "$FAKE_MOUNT" \
  --volume-name "Mac Launcher" \
  --background ".background/background.tiff" \
  --window-bounds "200,300,600,428" \
  --icon-size 112 \
  --text-size 13 \
  --icon "MacLauncher.app:165,228" \
  --icon "Applications:435,228"
if [[ -s "${FAKE_MOUNT}/.DS_Store" ]]; then
  pass "generated .DS_Store is non-empty"
else
  fail "generated .DS_Store is non-empty" "missing or empty: ${FAKE_MOUNT}/.DS_Store"
fi

if [[ "$WITH_PACKAGING" -eq 1 ]]; then
  echo "==> Running end-to-end ad-hoc universal packaging smoke test"
  OUT_DIR="${TMP_DIR}/release-out"
  assert_succeeds "release.sh builds ad-hoc universal DMG" \
    env -u DEVELOPER_ID_APPLICATION "$RELEASE_SCRIPT" \
      --version "0.0.1" \
      --build-number "42" \
      --output-dir "$OUT_DIR" \
      --allow-adhoc \
      --skip-notarize \
      --skip-tests

  RELEASE_ENV="${OUT_DIR}/release.env"
  DMG_PATH="$(read_env_value "$RELEASE_ENV" DMG_PATH)"
  SHA256="$(read_env_value "$RELEASE_ENV" SHA256)"

  assert_eq "release.env VERSION" "$(read_env_value "$RELEASE_ENV" VERSION)" "0.0.1"
  assert_eq "release.env BUILD_NUMBER" "$(read_env_value "$RELEASE_ENV" BUILD_NUMBER)" "42"
  assert_succeeds "checksum file verifies DMG" bash -c "cd \"$OUT_DIR\" && shasum -a 256 -c MacLauncher-0.0.1.dmg.sha256"

  PACKAGED_CASK="${TMP_DIR}/packaged-cask.rb"
  assert_succeeds "render-cask.sh renders packaged release cask" bash -c "\"$RENDER_CASK\" 0.0.1 \"$SHA256\" > \"$PACKAGED_CASK\""
  assert_succeeds "packaged release cask passes ruby -c" ruby -c "$PACKAGED_CASK"

  MOUNT_DIR="${TMP_DIR}/verify-mount"
  mkdir -p "$MOUNT_DIR"
  if hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$MOUNT_DIR" "$DMG_PATH" >/dev/null 2>&1; then
    DMG_MOUNTED=1
    pass "mounted built DMG read-only"
    if [[ -d "${MOUNT_DIR}/MacLauncher.app" ]]; then
      pass "DMG contains MacLauncher.app"
    else
      fail "DMG contains MacLauncher.app"
    fi
    if [[ -L "${MOUNT_DIR}/Applications" ]]; then
      pass "DMG contains Applications symlink"
    else
      fail "DMG contains Applications symlink"
    fi
    if [[ -f "${MOUNT_DIR}/.DS_Store" && -f "${MOUNT_DIR}/.background/background.tiff" ]]; then
      pass "DMG contains .DS_Store and hidden background.tiff"
    else
      fail "DMG contains .DS_Store and hidden background.tiff"
    fi
    APP_PLIST="${MOUNT_DIR}/MacLauncher.app/Contents/Info.plist"
    assert_eq "mounted app CFBundleShortVersionString" "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PLIST")" "0.0.1"
    assert_eq "mounted app CFBundleVersion" "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_PLIST")" "42"
    assert_succeeds "mounted MacLauncher.app passes codesign verify" codesign --verify --deep --strict "${MOUNT_DIR}/MacLauncher.app"
  else
    fail "mounted built DMG read-only"
  fi
fi

echo "==> Results: ${PASS_COUNT} passed, ${FAIL_COUNT} failed"
[[ "$FAIL_COUNT" -eq 0 ]]
