#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: $(basename "$0") <version> <sha256>" >&2
}

if [[ $# -ne 2 ]]; then
  usage
  exit 1
fi

VERSION="${1#v}"
SHA256="$2"

if ! (LC_ALL=C; [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]); then
  echo "Error: invalid version '$1' (expected X.Y.Z, optional leading v)" >&2
  exit 1
fi

if ! (LC_ALL=C; [[ "$SHA256" =~ ^[0-9a-f]{64}$ ]]); then
  echo "Error: invalid sha256 '$2' (expected 64 lowercase hex characters)" >&2
  exit 1
fi

cat <<EOF
cask "mac-launcher" do
  version "${VERSION}"
  sha256 "${SHA256}"

  url "https://github.com/tsndr/mac-launcher/releases/download/v#{version}/MacLauncher-#{version}.dmg"
  name "Mac Launcher"
  desc "Lightweight native Liquid Glass application launcher"
  homepage "https://tsndr.github.io/mac-launcher/"

  depends_on macos: :tahoe

  app "MacLauncher.app"

  uninstall quit: "com.tsndr.MacLauncher"

  zap trash: [
    "~/Library/Application Support/MacLauncher",
    "~/Library/Caches/com.tsndr.MacLauncher",
    "~/Library/Preferences/com.tsndr.MacLauncher.plist",
  ]
end
EOF
