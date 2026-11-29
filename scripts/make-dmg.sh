#!/bin/sh
# Build into a temporary stage, never ~/Applications. Sign, optionally notarize, and make a drag-to-install DMG.
# CI supplies EKIBEN_SIGN_IDENTITY and EKIBEN_NOTARY_KEY (a .p8 path), EKIBEN_NOTARY_KEY_ID, EKIBEN_NOTARY_ISSUER.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
dmg=${1:-$repo/.build/Ekiben.dmg}
mkdir -p "$(dirname "$dmg")"
# Resolve before changing folders: hdiutil and the checksum should agree on the destination.
dmg=$(cd "$(dirname "$dmg")" && pwd)/$(basename "$dmg")
stage=$(mktemp -d -t ekiben-dmg)
trap 'rm -rf "$stage"' EXIT
trap 'exit 1' HUP INT TERM
identity=${EKIBEN_SIGN_IDENTITY:--}
notarize=false
if [ -n "${EKIBEN_NOTARY_KEY:-}${EKIBEN_NOTARY_KEY_ID:-}${EKIBEN_NOTARY_ISSUER:-}" ]; then
  [ -n "${EKIBEN_NOTARY_KEY:-}" ] && [ -f "$EKIBEN_NOTARY_KEY" ] &&
    [ -n "${EKIBEN_NOTARY_KEY_ID:-}" ] && [ -n "${EKIBEN_NOTARY_ISSUER:-}" ] || {
      echo "error: provide all three EKIBEN_NOTARY_KEY, EKIBEN_NOTARY_KEY_ID and EKIBEN_NOTARY_ISSUER" >&2; exit 1;
    }
  [ "$identity" != - ] || { echo "error: notarization requires EKIBEN_SIGN_IDENTITY (Developer ID Application)" >&2; exit 1; }
  notarize=true
fi
"$repo/scripts/build-app.sh" "$stage"

submit() {
  report="$stage/notary.json"
  if ! xcrun notarytool submit "$1" --key "$EKIBEN_NOTARY_KEY" --key-id "$EKIBEN_NOTARY_KEY_ID" \
      --issuer "$EKIBEN_NOTARY_ISSUER" --wait --timeout 30m --output-format json > "$report"; then
    cat "$report" >&2
    return 1
  fi
  status=$(plutil -extract status raw -o - "$report")
  if [ "$status" != Accepted ]; then
    submission=$(plutil -extract id raw -o - "$report")
    xcrun notarytool log "$submission" --key "$EKIBEN_NOTARY_KEY" --key-id "$EKIBEN_NOTARY_KEY_ID" \
      --issuer "$EKIBEN_NOTARY_ISSUER" >&2 || true
    echo "error: notarization status is $status" >&2
    return 1
  fi
}

if [ "$notarize" = true ]; then
  # Staple the app before packaging it, so a copied-out app can be assessed offline too.
  ditto -c -k --keepParent "$stage/Ekiben.app" "$stage/Ekiben-notarize.zip"
  submit "$stage/Ekiben-notarize.zip"
  xcrun stapler staple "$stage/Ekiben.app"
  xcrun stapler validate "$stage/Ekiben.app"
  spctl --assess --type execute --verbose=2 "$stage/Ekiben.app"
  rm "$stage/Ekiben-notarize.zip" "$stage/notary.json"
fi
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
hdiutil create -volname Ekiben -srcfolder "$stage" -format UDZO -fs HFS+ "$dmg"
timestamp=--timestamp
[ "$identity" = - ] && timestamp=--timestamp=none
codesign --force --sign "$identity" "$timestamp" "$dmg"
codesign --verify --verbose=2 "$dmg"
if [ "$notarize" = true ]; then
  submit "$dmg"
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
else
  echo "Not notarized: development artifact (no notary credentials)."
fi
(cd "$(dirname "$dmg")" && shasum -a 256 "$(basename "$dmg")" > "$(basename "$dmg").sha256")
echo "Made $dmg"
