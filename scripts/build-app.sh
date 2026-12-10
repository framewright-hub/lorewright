#!/bin/zsh
# Builds dist/Lorewright.app (release, ad hoc signed, Hardened Runtime) with the sample world inside.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-0.21.0}"
# the version lands in file names, rm patterns and Info.plist: only digits and dots
VERSION_RE='^[0-9]+\.[0-9]+\.[0-9]+$'   # in a variable: works the same under bash and zsh
[[ "$VERSION" =~ $VERSION_RE ]] || { echo "VERSION must look like 1.2.3, not '$VERSION'" >&2; exit 1; }
TMPS=()
trap 'for t in ${TMPS[@]+"${TMPS[@]}"}; do rm -rf -- "$t"; done' EXIT
swift build -c release --product Lorewright
swift build -c release --product lw-check
swift build -c release --product lorewright-mcp
APP=dist/Lorewright.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Lorewright "$APP/Contents/MacOS/Lorewright"
cp .build/release/lorewright-mcp "$APP/Contents/MacOS/lorewright-mcp"   # read-only MCP helper for Claude and ChatGPT

# icon
ICONTMP=$(mktemp -d); TMPS+=("$ICONTMP"); ICONSET=$ICONTMP/AppIcon.iconset; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Assets/AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) Assets/AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Shortcuts and Siri actions (Sources/Lorewright/Intents.swift): the system reads them from Metadata.appintents,
# which only Xcode's appintentsmetadataprocessor makes. Without Xcode the app builds as before, without the actions.
INTENTS_TOOL="$(xcrun --find appintentsmetadataprocessor 2>/dev/null || true)"
CONSTS=$(find .build/out/Intermediates.noindex -path "*/Release/Lorewright-p.build/*" -name "*.swiftconstvalues" 2>/dev/null || true)
if [[ -n $INTENTS_TOOL && -n $CONSTS ]]; then
  LISTS="$(mktemp -d)"; TMPS+=("$LISTS")
  ls "$PWD"/Sources/LorewrightCore/*.swift "$PWD"/Sources/Lorewright/*.swift > "$LISTS/sources"
  printf "%s\n" "$CONSTS" | while read -r c; do realpath "$c"; done > "$LISTS/consts"
  XCODE_BUILD="$(xcodebuild -version 2>/dev/null | awk '/Build version/ { print $3 }')"
  "$INTENTS_TOOL" --output "$APP/Contents/Resources" --toolchain-dir "$(dirname "$(dirname "$(dirname "$INTENTS_TOOL")")")" \
    --module-name Lorewright --sdk-root "$(xcrun --show-sdk-path)" --xcode-version "${XCODE_BUILD:-unknown}" \
    --platform-family macOS --deployment-target 14.0 --target-triple arm64-apple-macos14.0 \
    --source-file-list "$LISTS/sources" --swift-const-vals-list "$LISTS/consts" --quiet-warnings 2>&1 \
    | grep -iE "error|warning" || true
  [[ -d "$APP/Contents/Resources/Metadata.appintents" ]] && echo "Shortcuts actions: Metadata.appintents added" \
    || echo "Shortcuts actions: metadata not made, the app works without them" >&2
else
  echo "Shortcuts actions skipped: needs Xcode (appintentsmetadataprocessor)" >&2
fi

# sample world (docs/SAMPLE-WORLD.md): world and manuscript are required, the rest is copied when present;
# never the answer key (key.json), a test oracle (check.py) or backups
SAMPLE="$APP/Contents/Resources/SampleWorld"
mkdir -p "$SAMPLE"
for f in world.json manuscript comments.json tasks.json maps notes-import.md README.md; do
  if [[ -e "SampleWorld/$f" ]]; then
    cp -R "SampleWorld/$f" "$SAMPLE/"
  elif [[ "$f" == "world.json" || "$f" == "manuscript" ]]; then
    echo "SampleWorld/$f is missing" >&2; exit 1
  else
    echo "SampleWorld/$f not found, the app ships without it" >&2
  fi
done
find "$SAMPLE" -name .DS_Store -delete
echo "Sample world: $(find "$SAMPLE/manuscript" -name '*.md' | wc -l | tr -d ' ') scenes, $(du -sh "$SAMPLE" | cut -f1)"

# String Catalog (English source, ready for translations) and licence
xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$APP/Contents/Resources" >/dev/null
cp LICENSE NOTICE CHANGELOG.md "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleName</key><string>Lorewright</string>
  <key>CFBundleDisplayName</key><string>Lorewright</string>
  <key>CFBundleIdentifier</key><string>com.framewright.lorewright</string>
  <key>CFBundleExecutable</key><string>Lorewright</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LorewrightUpdateKey</key><string>$(tr -d ' \n' < docs/release-key.pub)</string>
  <key>NSHumanReadableCopyright</key><string>Framewright. Apache License 2.0.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Lorewright keeps the tasks of a world in a Reminders list of its own, when you turn this on in the Privacy Center.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Lorewright adds writing sessions and milestones to a calendar named Lorewright and, if you allow it, shows other calendars as Busy on the Dashboard.</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>com.framewright.lorewright</string>
    <key>CFBundleURLSchemes</key><array><string>lorewright</string></array>
  </dict></array>
</dict></plist>
PLIST

# Reminders and Calendar under the hardened runtime need this entitlement (0.21)
ENT="$(mktemp -t lorewright-ent).plist"
cat > "$ENT" <<ENTPLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.security.personal-information.calendars</key><true/>
</dict></plist>
ENTPLIST

codesign --force --options runtime --timestamp=none -s - "$APP/Contents/MacOS/lorewright-mcp"
codesign --force --options runtime --timestamp=none --entitlements "$ENT" -s - "$APP"
rm -f "$ENT"
codesign --verify --strict "$APP" && echo "Built $APP ($VERSION)"

# distributables: zip and dmg next to the app
# no resource forks or extended attributes: with them, plain `unzip` adds ._ files and breaks the signature
( cd dist && rm -f "Lorewright-$VERSION".zip "Lorewright-$VERSION".zip.sha256 "Lorewright-$VERSION".zip.sig && ditto -c -k --keepParent --norsrc --noextattr --noqtn Lorewright.app Lorewright-$VERSION.zip \
  && shasum -a 256 Lorewright-$VERSION.zip > Lorewright-$VERSION.zip.sha256 )
if [[ "${DMG:-1}" == "1" ]]; then
  STAGE=$(mktemp -d); TMPS+=("$STAGE"); cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
  rm -f "dist/Lorewright-$VERSION.dmg"
  hdiutil create -quiet -volname "Lorewright $VERSION" -srcfolder "$STAGE" -ov -format UDZO "dist/Lorewright-$VERSION.dmg"
else
  # a dmg left from an earlier build of this version would be listed in SHA256SUMS with old contents
  rm -f "dist/Lorewright-$VERSION.dmg"
fi
( cd dist && rm -f SHA256SUMS SHA256SUMS.sig && shasum -a 256 Lorewright-$VERSION.zip $( [[ -f Lorewright-$VERSION.dmg ]] && echo Lorewright-$VERSION.dmg ) > SHA256SUMS )
# Ed25519 signature of the checksums; the private key lives in ~/.config/lorewright, never in the repo
# (the zip gets its own .zip.sha256 and .zip.sig for the in-app updater)
if [[ -f ~/.config/lorewright/release-ed25519.key ]]; then
  swift scripts/release-tool.swift sign dist/SHA256SUMS
  swift scripts/release-tool.swift sign dist/Lorewright-$VERSION.zip
  swift scripts/release-tool.swift verify dist/Lorewright-$VERSION.zip "$(tr -d ' \n' < docs/release-key.pub)"
  swift scripts/release-tool.swift verify dist/SHA256SUMS "$(tr -d ' \n' < docs/release-key.pub)"
else echo "No signing key: SHA256SUMS and the zip left unsigned"; fi
echo "Packages:"; ls -la dist | grep -E "zip|dmg|SHA"
