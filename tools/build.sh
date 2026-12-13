#!/bin/bash
# Local development build for a Mac signed in to Xcode. No install or upload.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DEVELOPMENT_TEAM:=77T478WD4X}"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
export CLANG_MODULE_CACHE_PATH="$scratch/cache"
python3 -B -m unittest discover -s tests -v
xcrun swift tools/validate.swift Extensions/Ads/blockerList.json Extensions/Privacy/blockerList.json
xcodebuild -quiet -project QuietBrowse.xcodeproj -scheme QuietBrowse -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$scratch/Derived" \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic "$@" build
app="$scratch/Derived/Build/Products/Release/QuietBrowse.app"
codesign --verify --deep --strict --verbose=1 "$app"
group=$(plutil -extract QuietRulesGroup raw "$app/Contents/Info.plist")
test -n "$group"
for category in Ads Privacy; do
    plugin="$app/Contents/PlugIns/QuietBrowse$category.appex"
    test "$group" = "$(plutil -extract QuietRulesGroup raw "$plugin/Contents/Info.plist")"
    cmp "Extensions/$category/blockerList.json" "$plugin/Contents/Resources/blockerList.json"
done
build=$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
archive="QuietBrowse-$version-$build.zip"
ditto -c -k --keepParent --norsrc "$app" "$scratch/$archive"
ditto -x -k "$scratch/$archive" "$scratch/check"
codesign --verify --deep --strict "$scratch/check/QuietBrowse.app"
mkdir -p Build
mv "$scratch/$archive" "Build/$archive"
printf 'Verified Mac development build %s/Build/%s\n' "$PWD" "$archive"
