#!/bin/sh
# Builds Ekiben.app into the given folder, ~/Applications by default.
# Signing is explicit: EKIBEN_SIGN_IDENTITY for Developer ID, otherwise ad hoc (no Keychain identity is chosen).
set -eu
name="Ekiben"
bundle_id="app.ekiben.Ekiben"
repo=$(cd "$(dirname "$0")/.." && pwd)
app="${1:-$HOME/Applications}/$name.app"
version=${EKIBEN_VERSION:-0.1.0}
version=${version#v}
printf '%s\n' "$version" | LC_ALL=C grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || {
  echo "error: EKIBEN_VERSION must be X.Y.Z or vX.Y.Z" >&2; exit 1;
}
[ "$(git -C "$repo" rev-parse --is-shallow-repository)" = false ] || {
  echo "error: fetch full git history for the commit-count build number" >&2; exit 1;
}
build=${EKIBEN_BUILD:-$(git -C "$repo" rev-list --count HEAD)}
# One-click updates: Sparkle installs only archives signed by the matching private key (a GitHub secret).
# Without a public key the app links to the release page instead. The overrides are for local update tests.
sparkle_public_key=${EKIBEN_SPARKLE_PUBLIC_KEY-vGzwGjnz6hWAgwYklm+3ILLhqT1z5uZy8solT/NTFW4=}
sparkle_feed=${EKIBEN_SPARKLE_FEED:-https://github.com/areguig/ekiben/releases/latest/download/appcast.xml}
# Swift 6.4's resource accessor finds SwiftPM bundles in Contents/Resources on another Mac.
compiler=$(swift --version | sed -n 's/.*Apple Swift version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p')
set -- $compiler
[ "$#" = 2 ] && { [ "$1" -gt 6 ] || { [ "$1" -eq 6 ] && [ "$2" -ge 4 ]; }; } || {
  echo "error: packaging needs Apple Swift 6.4 (Xcode 27) or newer for portable resource bundles" >&2; exit 1;
}

swift build -c release --package-path "$repo" --product Ekiben
swift build -c release --package-path "$repo" --product ekiben-cli
bin=$(swift build -c release --package-path "$repo" --show-bin-path)

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$bin/Ekiben" "$app/Contents/MacOS/$name"
install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/$name"
ditto "$bin/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
# The XPC services are only for sandboxed apps; Ekiben is not sandboxed.
rm -rf "$app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices" "$app/Contents/Frameworks/Sparkle.framework/XPCServices"
cp "$bin/ekiben-cli" "$app/Contents/MacOS/ekiben-cli"
cp -R "$bin/Ekiben_EkibenCore.bundle" "$app/Contents/Resources/"
cp "$repo/assets/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundleDisplayName</key><string>$name</string>
  <key>CFBundleIdentifier</key><string>$bundle_id</string>
  <key>CFBundleExecutable</key><string>$name</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Calendar widgets show your next events. Nothing leaves this Mac.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Reminders widgets show what is due today. Nothing leaves this Mac.</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>app.ekiben.links</string>
    <key>CFBundleURLSchemes</key><array><string>ekiben</string></array>
    <key>CFBundleTypeRole</key><string>Viewer</string>
  </dict></array>
PLIST
if [ -n "$sparkle_public_key" ]; then
  cat >> "$app/Contents/Info.plist" <<PLIST
  <key>SUFeedURL</key><string>$sparkle_feed</string>
  <key>SUPublicEDKey</key><string>$sparkle_public_key</string>
  <key>SUEnableAutomaticChecks</key><false/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
PLIST
fi
echo '</dict></plist>' >> "$app/Contents/Info.plist"
plutil -lint -s "$app/Contents/Info.plist"
identity=${EKIBEN_SIGN_IDENTITY:--}
timestamp=--timestamp
runtime="--options runtime"
# Ad hoc builds have no Team ID, so the hardened runtime's library validation would refuse Sparkle.framework.
# Notarization, which needs the hardened runtime, only applies to Developer ID builds.
[ "$identity" = - ] && { timestamp=--timestamp=none; runtime=; }
# Unsandboxed: local networking, notifications, Process and ordinary Keychain items need no entitlements;
# Calendar and Reminders widgets need the calendars one (assets/Ekiben.entitlements).
# Sign inside out. Neither executable needs JIT, unsigned libraries, Apple Events or get-task-allow.
sparkle="$app/Contents/Frameworks/Sparkle.framework"
codesign --force --sign "$identity" $runtime "$timestamp" "$sparkle/Versions/B/Autoupdate"
codesign --force --sign "$identity" $runtime "$timestamp" "$sparkle/Versions/B/Updater.app"
codesign --force --sign "$identity" $runtime "$timestamp" "$sparkle"
codesign --force --sign "$identity" $runtime "$timestamp" "$app/Contents/MacOS/ekiben-cli"
codesign --force --sign "$identity" $runtime "$timestamp" --entitlements "$repo/assets/Ekiben.entitlements" "$app"
if [ "$identity" != - ]; then
  codesign -dv --verbose=4 "$app" 2>&1 | grep -q '^Authority=Developer ID Application' || {
    echo "error: release signing requires a Developer ID Application certificate" >&2; exit 1;
  }
fi
codesign --verify --strict --verbose=2 "$app/Contents/MacOS/ekiben-cli"
codesign --verify --deep --strict --verbose=2 "$app"
# Both version commands must print what this script stamped, and exit without launching the app.
for exe in Ekiben ekiben-cli; do
  printed=$("$app/Contents/MacOS/$exe" --version)
  [ "$printed" = "Ekiben $version ($build)" ] || {
    echo "error: $exe --version printed '$printed', expected 'Ekiben $version ($build)'" >&2; exit 1;
  }
done
echo "Built $app (version $version, build $build)"
