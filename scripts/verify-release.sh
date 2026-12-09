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
ZIP=$(awk '/\.zip$/{print $2}' SHA256SUMS | head -1)
[[ -n "$ZIP" && "$ZIP" != */* ]] || { echo "SHA256SUMS names no zip in this folder" >&2; exit 1; }
# the in-app updater checks the zip's own signature: check it too
if [[ -f "$ZIP.sig" ]]; then swift "$TOOL" verify "$ZIP" "$PUBKEY"; else echo "No $ZIP.sig: the in-app updater will refuse this release" >&2; exit 1; fi
T=$(mktemp -d); trap 'rm -rf -- "$T"' EXIT
ditto -x -k "$ZIP" "$T"
codesign --verify --strict --deep "$T/Lorewright.app"
# read the whole output first: grep -q in a pipe closes it early, and pipefail then reports a failure
SIGN_INFO="$(codesign -d --verbose=2 "$T/Lorewright.app" 2>&1)"
if [[ "$SIGN_INFO" == *"flags="*"runtime"* ]]; then echo "Hardened Runtime: on"
else echo "Hardened Runtime is off in $ZIP" >&2; exit 1; fi
echo "Release verified: $ZIP"
