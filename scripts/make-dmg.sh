#!/bin/zsh
# M13-03: the direct-download build for albumaster.com.
#
#   scripts/make-dmg.sh
#
# Archives the Direct configuration, exports it with Developer ID (hardened
# runtime, sandbox, the same four entitlements as the App Store build),
# notarizes and staples the app, wraps it in AlbumAster-<version>.dmg with an
# Applications shortcut (plain hdiutil), signs, notarizes and staples the DMG,
# then verifies both and prints the SHA-256.
#
# Writes ../pm/dist/AlbumAster-<version>.dmg and a log next to it. Touches
# nothing in App Store Connect and never uses -allowProvisioningUpdates.
#
# Needs, in the login keychain:
#   - a "Developer ID Application: … (5A8PDHYYC3)" certificate with its private key
#   - a notarytool profile, by default named AlbumAster (override with
#     NOTARY_PROFILE=name). Create it once with:
#       xcrun notarytool store-credentials AlbumAster \
#         --apple-id <apple-id-email> --team-id 5A8PDHYYC3
#     (it asks for an app-specific password; nothing is written to a file)
set -euo pipefail

team=5A8PDHYYC3
profile=${NOTARY_PROFILE:-AlbumAster}
repo=${0:A:h:h}
project="$repo/AlbumAster/AlbumAster.xcodeproj"
dist="${repo:h}/pm/dist"
expected_entitlements=(
  com.apple.security.app-sandbox
  com.apple.security.files.bookmarks.app-scope
  com.apple.security.files.user-selected.read-only
  com.apple.security.personal-information.photos-library
)

fail() { print -u2 "make-dmg: $*"; exit 1; }
step() { print "\n== $*"; }

# --- Preflight: both credentials, before any slow work --------------------
identity=$(security find-identity -v -p codesigning \
  | sed -n "s/^ *[0-9]*) \([0-9A-F]\{40\}\) \"\(Developer ID Application: .*($team)\)\"$/\1 \2/p" | head -1)
[[ -n $identity ]] || fail "no \"Developer ID Application: … ($team)\" identity in the keychain.
  Xcode › Settings › Accounts › your Apple ID › team $team › Manage Certificates… › + › Developer ID Application."
identity_hash=${identity%% *}
identity_name=${identity#* }
xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1 \
  || fail "notarytool profile \"$profile\" is missing or doesn't sign in. Create it with:
  xcrun notarytool store-credentials $profile --apple-id <apple-id-email> --team-id $team"

version=$(xcodebuild -project "$project" -scheme "AlbumAster Direct" -configuration Direct -showBuildSettings 2>/dev/null \
  | awk -F' = ' '/^ *MARKETING_VERSION = /{print $2; exit}')
build=$(xcodebuild -project "$project" -scheme "AlbumAster Direct" -configuration Direct -showBuildSettings 2>/dev/null \
  | awk -F' = ' '/^ *CURRENT_PROJECT_VERSION = /{print $2; exit}')
[[ -n $version && -n $build ]] || fail "could not read the version from the project"

mkdir -p "$dist"
dmg="$dist/AlbumAster-$version.dmg"
log="$dist/AlbumAster-$version.log"
exec > >(tee "$log") 2>&1
work=$(mktemp -d -t albumaster-dmg)
trap 'rm -rf "$work"' EXIT
print "Album Aster $version ($build), Direct, signed by $identity_name"

# --- Archive and export with Developer ID ---------------------------------
step "Archive (Direct)"
xcodebuild -project "$project" -scheme "AlbumAster Direct" -configuration Direct \
  -destination 'generic/platform=macOS' -archivePath "$work/AlbumAster.xcarchive" archive -quiet

step "Export (developer-id)"
cat > "$work/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>$team</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>$identity_hash</string>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath "$work/AlbumAster.xcarchive" \
  -exportOptionsPlist "$work/ExportOptions.plist" -exportPath "$work/export" -quiet
app="$work/export/Album Aster.app"
[[ -d $app ]] || fail "export produced no app"

step "Check the exported app"
codesign --verify --deep --strict --verbose=2 "$app"
details=$(codesign -dvv "$app" 2>&1)
print -r -- "$details" | grep -E '^(Identifier|Authority=Developer ID Application|TeamIdentifier|Timestamp|CodeDirectory)'
print -r -- "$details" | grep -q '^Identifier=com.igalness.albumaster$' || fail "unexpected bundle identifier"
print -r -- "$details" | grep -q 'flags=.*runtime' || fail "hardened runtime is off"
actual=$(codesign -d --entitlements - --xml "$app" 2>/dev/null \
  | plutil -convert json -o - - | python3 -c 'import json,sys; [print(k) for k,v in sorted(json.load(sys.stdin).items()) if v is True]')
[[ $actual == ${(F)expected_entitlements} ]] || fail "entitlements differ from the App Store build:
$actual"
print "Entitlements: ${(j:, :)expected_entitlements}"

# --- Notarize and staple ---------------------------------------------------
# notarize <file>: submits, waits, prints the submission ID; fails unless Accepted.
notarize() {
  local file=$1 result id notary_status
  result=$(xcrun notarytool submit "$file" --keychain-profile "$profile" --wait --output-format json)
  id=$(print -r -- "$result" | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')
  notary_status=$(print -r -- "$result" | python3 -c 'import json,sys; print(json.load(sys.stdin)["status"])')
  print "Submission $id: $notary_status"
  xcrun notarytool log "$id" --keychain-profile "$profile" "$work/notary-$id.json" >/dev/null 2>&1 \
    && python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("Issues:", d.get("issues") or "none")' "$work/notary-$id.json"
  [[ $notary_status == Accepted ]] || fail "notarization of ${file:t} was not accepted"
}

step "Notarize the app"
ditto -c -k --keepParent "$app" "$work/AlbumAster.zip"
notarize "$work/AlbumAster.zip"
xcrun stapler staple "$app"

# --- DMG ---------------------------------------------------------------------
step "Build ${dmg:t}"
mkdir "$work/dmg"
ditto "$app" "$work/dmg/Album Aster.app"
ln -s /Applications "$work/dmg/Applications"
rm -f "$dmg"
hdiutil create -volname "Album Aster" -srcfolder "$work/dmg" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$dmg"
codesign --sign "$identity_hash" --timestamp --identifier com.igalness.albumaster.dmg "$dmg"

step "Notarize the DMG"
notarize "$dmg"
xcrun stapler staple "$dmg"

# --- Verify --------------------------------------------------------------------
step "Verify"
print '$ spctl -a -vv "Album Aster.app"'
spctl -a -vv "$app"
print "\$ spctl -a -t open --context context:primary-signature -v ${dmg:t}"
spctl -a -t open --context context:primary-signature -v "$dmg"
print '$ xcrun stapler validate "Album Aster.app"'
xcrun stapler validate "$app"
print "\$ xcrun stapler validate ${dmg:t}"
xcrun stapler validate "$dmg"

step "Result"
print "$dmg"
print "Size: $(stat -f %z "$dmg") bytes ($(du -h "$dmg" | cut -f1))"
print "SHA-256: $(shasum -a 256 "$dmg" | cut -d' ' -f1)"
