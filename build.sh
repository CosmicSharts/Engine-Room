#!/bin/bash
# Builds Engine Room and puts a signed "Engine Room.app" next to this file, or in the folder given: ./build.sh [folder]
# Needs Xcode. The compiling happens in ~/Library/Caches/EngineRoomBuild, so a shared disk only ever sees the finished app.
set -euo pipefail
source "$(dirname "$0")/env.sh"
OUT="$(cd "${1:-$ROOT}" && pwd)"
VERSION="1.0.0"

nice -n 5 xcrun swift build -c release --package-path "$ROOT" --scratch-path "$BUILD" --jobs "$JOBS" --product EngineRoom
BIN="$BUILD/release/EngineRoom"

STAGE="$(mktemp -d "$BUILD/stage.XXXXXX")"; trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Engine Room.app"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$STAGE/Icon.iconset"
cp "$BIN" "$APP/Contents/MacOS/Engine Room"
strip -x "$APP/Contents/MacOS/Engine Room"
cp -R "$ROOT/Resources/Art" "$APP/Contents/Resources/Art"     # the photo-real parts, made by the scripts in Art/
ER_ART="$ROOT/Resources/Art" "$BIN" --icon "$STAGE/Icon.iconset"     # the app puts its own icon together
iconutil -c icns -o "$APP/Contents/Resources/Icon.icns" "$STAGE/Icon.iconset"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.cosmicsharts.engine-room</string>
  <key>CFBundleName</key><string>Engine Room</string>
  <key>CFBundleDisplayName</key><string>Engine Room</string>
  <key>CFBundleExecutable</key><string>Engine Room</string>
  <key>CFBundleIconFile</key><string>Icon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d.%H%M)</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>en-GB</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
</dict></plist>
PLIST
plutil -lint -s "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"                          # for this Mac and others you carry it to; Apple has not checked it
codesign --verify --strict "$APP"

rm -rf "$OUT/Engine Room.app.new"
ditto --norsrc --noextattr --noqtn "$APP" "$OUT/Engine Room.app.new"
codesign --verify "$OUT/Engine Room.app.new"              # not --strict: a shared disk adds marks of its own to every file
diff -rq "$APP" "$OUT/Engine Room.app.new"
rm -rf "$OUT/Engine Room.app"; mv "$OUT/Engine Room.app.new" "$OUT/Engine Room.app"
echo "Built $OUT/Engine Room.app, version $VERSION, $(du -sh "$APP" | cut -f1 | tr -d ' ')"
