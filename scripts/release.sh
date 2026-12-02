#!/usr/bin/env bash
# Builds, signs, notarizes and packages a release: dist/Voice-<version>.dmg.
#
#   scripts/release.sh             the real thing; needs the credentials in docs/RELEASE.md
#   scripts/release.sh --dry-run   no credentials: ad-hoc signed, not notarized, for testing the
#                                  packaging steps only. The DMG it makes must not be distributed.
#
# Safe to run again: dist/ is emptied first.
#
# Notarization credentials, one of:
#   - a keychain profile (default name voice-notary, override with NOTARY_PROFILE), created once with
#       xcrun notarytool store-credentials voice-notary --apple-id … --team-id … --password …
#   - an App Store Connect API key, for CI: NOTARY_KEY (path to the .p8), NOTARY_KEY_ID, NOTARY_ISSUER
set -euo pipefail
cd "$(dirname "$0")/.."

dry_run=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    *) echo "usage: scripts/release.sh [--dry-run]" >&2; exit 2 ;;
  esac
done

step() { printf '\n==> %s\n' "$*"; }
fail() { echo "error: $*" >&2; exit 1; }

notary_args=()
if [ "$dry_run" = 0 ]; then
  [ -f Config/Release.xcconfig ] \
    || fail "Config/Release.xcconfig is missing. Copy Config/Release.xcconfig.template (docs/RELEASE.md)."
  security find-identity -v -p codesigning | grep -q "Developer ID Application" \
    || fail "no Developer ID Application certificate in the keychain."
  if [ -n "${NOTARY_KEY:-}" ]; then
    [ -n "${NOTARY_KEY_ID:-}" ] && [ -n "${NOTARY_ISSUER:-}" ] \
      || fail "NOTARY_KEY needs NOTARY_KEY_ID and NOTARY_ISSUER."
    notary_args=(--key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
  else
    notary_args=(--keychain-profile "${NOTARY_PROFILE:-voice-notary}")
  fi
fi

version="$(sed -nE 's/^ +MARKETING_VERSION: "?([^"]+)"?$/\1/p' project.yml)"
[ -n "$version" ] || fail "cannot read MARKETING_VERSION from project.yml."

dist="dist"
archive="$dist/Voice.xcarchive"
app="$dist/export/Voice.app"
zip="$dist/Voice-$version.zip"
dmg="$dist/Voice-$version.dmg"

notarize() {
  xcrun notarytool submit "$1" "${notary_args[@]}" --wait
}

step "Cleaning $dist/"
rm -rf "$dist"
mkdir -p "$dist/export"

step "Generating the project"
./scripts/bootstrap.sh >/dev/null

step "1/7 Archiving Voice $version"
xcodebuild archive \
  -project Voice.xcodeproj \
  -scheme Voice \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$archive" \
  -derivedDataPath build \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  | tail -n 5

step "2/7 Exporting the app"
if [ "$dry_run" = 1 ]; then
  ditto "$archive/Products/Applications/Voice.app" "$app"
else
  xcodebuild -exportArchive \
    -archivePath "$archive" \
    -exportPath "$dist/export" \
    -exportOptionsPlist App/Resources/ExportOptions.plist \
    | tail -n 5
fi
codesign --verify --deep --strict --verbose=2 "$app"

step "3/7 Notarizing the app"
ditto -c -k --keepParent "$app" "$zip"
if [ "$dry_run" = 1 ]; then
  echo "skipped (dry run)"
else
  notarize "$zip"
fi

step "4/7 Stapling the app"
if [ "$dry_run" = 1 ]; then
  echo "skipped (dry run)"
else
  xcrun stapler staple "$app"
fi
rm -f "$zip"

step "5/7 Building the DMG"
staging="$dist/dmg"
mkdir -p "$staging"
ditto "$app" "$staging/Voice.app"
ln -s /Applications "$staging/Applications"
hdiutil create -volname "Voice $version" -srcfolder "$staging" -format UDZO -ov "$dmg" >/dev/null
rm -rf "$staging"

step "6/7 Signing, notarizing and stapling the DMG"
if [ "$dry_run" = 1 ]; then
  echo "skipped (dry run)"
else
  codesign --sign "Developer ID Application" --timestamp "$dmg"
  notarize "$dmg"
  xcrun stapler staple "$dmg"
fi

step "7/7 Gatekeeper check"
if [ "$dry_run" = 1 ]; then
  echo "skipped (dry run)"
  hdiutil verify "$dmg" >/dev/null
else
  spctl -a -t open --context context:primary-signature -v "$dmg"
fi

rm -rf "$archive" "$dist/export"
if [ "$dry_run" = 1 ]; then
  echo
  echo "DRY RUN: $dmg is ad-hoc signed and not notarized. Do not distribute it."
else
  echo
  echo "Release ready: $dmg"
fi
