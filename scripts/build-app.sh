#!/bin/sh
# Builds Ekiben.app into the given folder, ~/Applications by default.
# Signing: EKIBEN_SIGN_IDENTITY if set, else the first Developer ID or Apple Development identity, else ad hoc.
set -eu
name="Ekiben"
bundle_id="app.ekiben.Ekiben"
repo=$(cd "$(dirname "$0")/.." && pwd)
app="${1:-$HOME/Applications}/$name.app"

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
  <key>CFBundleShortVersionString</key><string>${EKIBEN_VERSION:-0.1.0}</string>
  <key>CFBundleVersion</key><string>$(git -C "$repo" rev-list --count HEAD 2>/dev/null || echo 0)</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>app.ekiben.links</string>
    <key>CFBundleURLSchemes</key><array><string>ekiben</string></array>
    <key>CFBundleTypeRole</key><string>Viewer</string>
  </dict></array>
</dict></plist>
PLIST
identities=$(security find-identity -v -p codesigning 2>/dev/null || true)
identity=${EKIBEN_SIGN_IDENTITY:-$(printf '%s\n' "$identities" | awk '/Developer ID Application/ { print $2; exit }')}
identity=${identity:-$(printf '%s\n' "$identities" | awk '/Apple Development/ { print $2; exit }')}
identity=${identity:--}
codesign --force --sign "$identity" --options runtime "$app/Contents/MacOS/ekiben-cli"
codesign --force --sign "$identity" --options runtime "$app"
echo "Built $app"
