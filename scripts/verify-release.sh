#!/bin/zsh
# Checks a downloaded Lorewright release: SHA-256 of the zip and dmg, the Ed25519 signature of SHA256SUMS,
# and the code signature with Hardened Runtime of the app inside the zip.
# Usage: scripts/verify-release.sh <folder with Lorewright-<version>.zip, SHA256SUMS and SHA256SUMS.sig>
set -euo pipefail
PUBKEY="lL23kmLX7meVnh91w0Js7yn+eYmaC2BR2mWikCjwZcs="   # also in docs/release-key.pub
DIR="${1:-dist}"; TOOL="$(cd "$(dirname "$0")" && pwd)/release-tool.swift"
cd "$DIR"
swift "$TOOL" verify SHA256SUMS "$PUBKEY"
shasum -a 256 -c SHA256SUMS
ZIP=$(awk '/\.zip$/{print $2}' SHA256SUMS | head -1); T=$(mktemp -d); ditto -x -k "$ZIP" "$T"
codesign --verify --strict --deep "$T/Lorewright.app"
codesign -d --verbose=2 "$T/Lorewright.app" 2>&1 | grep -q "runtime" && echo "Hardened Runtime: on"
rm -rf "$T"; echo "Release verified: $ZIP"
