# Releasing Mac Launcher

This guide covers runner prerequisites, configuring signing secrets, cutting releases, and maintaining the official Homebrew Cask.

## Prerequisites

- **Self-hosted runner**: `.github/workflows/release.yml` requires an online GitHub Actions runner with the labels `[self-hosted, macOS, ARM64]`, Xcode 26.0+, Homebrew, `xcodegen`, and `gh`.

## 1. One-Time GitHub Secrets Setup

Add the following repository secrets under **Settings > Secrets and variables > Actions** on GitHub (`tsndr/mac-launcher`):

| Secret | Required | Description |
| --- | --- | --- |
| `APPLE_CERTIFICATE_BASE64` | Yes | Base64-encoded `.p12` export of your **Developer ID Application** certificate and private key |
| `APPLE_CERTIFICATE_PASSWORD` | Yes | Password used when exporting the `.p12` certificate |
| `DEVELOPER_ID_APPLICATION` | Yes | Exact signing identity string, e.g. `Developer ID Application: Your Name (TEAMID)` |
| `APPLE_TEAM_ID` | Recommended | 10-character Apple Developer Team ID |
| `APP_STORE_CONNECT_API_KEY_BASE64` | Yes | Base64-encoded `.p8` App Store Connect API private key (App Manager or Developer role) |
| `APP_STORE_CONNECT_API_KEY_ID` | Yes | 10-character Key ID from App Store Connect |
| `APP_STORE_CONNECT_API_ISSUER_ID` | Yes | Issuer UUID from App Store Connect |
| `HOMEBREW_GITHUB_API_TOKEN` | Optional | GitHub Personal Access Token (`public_repo` scope) used by `brew bump-cask-pr` (prefer a dedicated bot account rather than a personal account) |

### Exporting secrets on macOS

1. Open **Keychain Access**, select your **Developer ID Application** certificate (including its private key), and export it as `DeveloperIDApplication.p12`.
2. In App Store Connect (**Users and Access > Integrations > App Store Connect API**), create a key and download `AuthKey_<KEY_ID>.p8`.
3. Encode both files as single-line Base64 and check your signing identity string:

```sh
# Copy Base64-encoded .p12 certificate to clipboard (for APPLE_CERTIFICATE_BASE64)
base64 -i DeveloperIDApplication.p12 | tr -d '\n' | pbcopy

# Copy Base64-encoded .p8 API key to clipboard (for APP_STORE_CONNECT_API_KEY_BASE64)
base64 -i AuthKey_XXXXXXXXXX.p8 | tr -d '\n' | pbcopy

# Print the exact DEVELOPER_ID_APPLICATION identity string
security find-identity -v -p codesigning
```

Delete both the temporary `DeveloperIDApplication.p12` certificate export and the temporary `AuthKey_<KEY_ID>.p8` private key from disk once saved to GitHub Secrets.

## 2. Cutting a Release

### Standard tag release

Create and push an annotated `vX.Y.Z` tag to `origin` (the tag is stamped into `Info.plist` at build time; `project.yml` keeps a static `0.0.0` placeholder for local dev builds):

```sh
git tag -a v1.0.0 -m "Release v1.0.0"
git push origin v1.0.0
```

The `Release` workflow (`.github/workflows/release.yml`) automatically:

- Runs unit tests (`make test`) and pipeline contract tests (`./scripts/test-release-pipeline.sh`).
- Builds a universal (`arm64` + `x86_64`) Release app with Hardened Runtime, signs, notarizes, staples, and verifies `MacLauncher.app` (`spctl`), then packages `MacLauncher-X.Y.Z.dmg`, signs and notarizes the DMG, staples its ticket, and verifies Gatekeeper assessment (`spctl`).
- Generates `update.json` (used by the built-in auto-updater via `releases/latest/download/update.json`) and renders/syntax-checks `mac-launcher.rb`.
- Uploads `MacLauncher-X.Y.Z.dmg`, `MacLauncher-X.Y.Z.dmg.sha256`, `update.json`, and `mac-launcher.rb` as workflow artifacts.
- Publishes the GitHub Release `vX.Y.Z` with generated release notes and attached DMG, SHA-256 checksum, and `update.json`.
- Runs `bump-homebrew-cask` if `HOMEBREW_GITHUB_API_TOKEN` is set and the cask already exists in `Homebrew/homebrew-cask`.

### Manual dry run (`workflow_dispatch`)

To test the build and packaging pipeline without publishing a GitHub Release or bumping Homebrew:

1. Open **Actions > Release > Run workflow** (or run `gh workflow run release.yml -f dry_run=true`).
2. Optionally enter a `version` (defaults to `0.0.0` for dry runs; required when `dry_run` is `false`).
3. Leave `dry_run` checked (`true`).

If signing secrets are configured, the dry run tests full Developer ID signing and notarization. If `APPLE_CERTIFICATE_BASE64` is not set yet, the dry run falls back to ad-hoc signing (`--allow-adhoc --skip-notarize`) so packaging and cask rendering can still be verified end-to-end.

## 3. Submitting the Initial Homebrew Cask

Until `mac-launcher` is accepted into `Homebrew/homebrew-cask`, the `bump-homebrew-cask` job exits cleanly with instructions and does not fail releases.

### Opening the initial PR

1. Download `mac-launcher.rb` from the `mac-launcher-X.Y.Z` workflow artifact (or generate it locally with `./scripts/render-cask.sh <version> <sha256>`).
2. Copy `mac-launcher.rb` into your local `homebrew/cask` tap:

```sh
brew tap --force homebrew/cask
cp mac-launcher.rb "$(brew --repository homebrew/cask)/Casks/m/mac-launcher.rb"
```

3. Run strict Homebrew audit, style checks, and a local install test:

```sh
HOMEBREW_NO_INSTALL_FROM_API=1 brew audit --cask --new --strict mac-launcher
HOMEBREW_NO_INSTALL_FROM_API=1 brew style --fix mac-launcher
HOMEBREW_NO_INSTALL_FROM_API=1 brew install --cask mac-launcher
```

4. Commit `Casks/m/mac-launcher.rb` on a branch in your fork of `Homebrew/homebrew-cask` and open a pull request.

### Automatic bumps on subsequent releases

Once the initial PR is merged into `Homebrew/homebrew-cask` and `HOMEBREW_GITHUB_API_TOKEN` is configured, every future published release detects `homebrew/cask/mac-launcher` and automatically runs:

```sh
brew bump-cask-pr --no-browse --version="$VERSION" --sha256="$SHA256" mac-launcher
```
