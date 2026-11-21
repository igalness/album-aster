#!/bin/zsh
# M13-02: checks the distribution switch.
#   1. Release (App Store) and Direct both build.
#   2. The two apps have the same Info.plist, entitlements and resources.
#   3. Settings › About in each reads the right line (AlbumAsterDistributionUITests).
# The UI test only opens Settings and goes back. Outside Debug it runs on
# whatever the app has scanned on this Mac, without changing it.
set -euo pipefail

repo=${0:A:h:h}
project="$repo/AlbumAster/AlbumAster.xcodeproj"
work=$(mktemp -d -t albumaster-distribution)
trap 'rm -rf "$work"' EXIT

for configuration in Release Direct; do
  print "== Build $configuration"
  xcodebuild -project "$project" -scheme AlbumAster -configuration $configuration \
    -derivedDataPath "$work/dd" build -quiet 2>&1 | sed '/^note: Removed stale/d'
  app="$work/dd/Build/Products/$configuration/Album Aster.app"
  plutil -convert xml1 -o "$work/$configuration-info.plist" "$app/Contents/Info.plist"
  codesign -d --entitlements :- "$app" 2>/dev/null | plutil -convert xml1 -o "$work/$configuration-entitlements.plist" -
  (cd "$app/Contents/Resources" && find . | sort) > "$work/$configuration-resources.txt"
done

for part in info.plist entitlements.plist resources.txt; do
  if ! diff -u "$work/Release-$part" "$work/Direct-$part"; then
    print "FAIL: Release and Direct differ in $part"; exit 1
  fi
done
print "Release and Direct: same Info.plist, entitlements and resources"

for configuration in Release Direct; do
  print "== About in $configuration"
  xcodebuild -project "$project" -scheme AlbumAster -configuration $configuration \
    -derivedDataPath "$work/dd" test -quiet -resultBundlePath "$work/$configuration.xcresult" \
    -only-testing:AlbumAsterUITests/AlbumAsterDistributionUITests 2>&1 | sed '/^note: Removed stale/d'
  summary=$(xcrun xcresulttool get test-results summary --path "$work/$configuration.xcresult")
  print -r -- "$summary" | grep -E '"(result|passedTests|failedTests|skippedTests)"'
  print -r -- "$summary" | grep -q '"passedTests" : 1,' && print -r -- "$summary" | grep -q '"result" : "Passed"' \
    || { print "FAIL: About test did not pass in $configuration"; exit 1; }
done
print "PASS: both configurations build and About names the distribution"
