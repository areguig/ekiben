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
build=$(git -C "$repo" rev-list --count HEAD)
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
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Ekiben" "$app/Contents/MacOS/$name"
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
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>app.ekiben.links</string>
    <key>CFBundleURLSchemes</key><array><string>ekiben</string></array>
    <key>CFBundleTypeRole</key><string>Viewer</string>
  </dict></array>
</dict></plist>
PLIST
identity=${EKIBEN_SIGN_IDENTITY:--}
timestamp=--timestamp
[ "$identity" = - ] && timestamp=--timestamp=none
# Unsandboxed: local networking, notifications, Process and ordinary Keychain items need no entitlements.
# Sign inside out. Neither executable needs JIT, unsigned libraries, Apple Events or get-task-allow.
codesign --force --sign "$identity" --options runtime "$timestamp" "$app/Contents/MacOS/ekiben-cli"
codesign --force --sign "$identity" --options runtime "$timestamp" "$app"
if [ "$identity" != - ]; then
  codesign -dv --verbose=4 "$app" 2>&1 | grep -q '^Authority=Developer ID Application' || {
    echo "error: release signing requires a Developer ID Application certificate" >&2; exit 1;
  }
fi
codesign --verify --strict --verbose=2 "$app/Contents/MacOS/ekiben-cli"
codesign --verify --deep --strict --verbose=2 "$app"
echo "Built $app (version $version, build $build)"
