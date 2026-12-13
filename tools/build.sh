#!/bin/bash
# Local development build for a Mac signed in to Xcode. No install or upload.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DEVELOPMENT_TEAM:=77T478WD4X}"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
export CLANG_MODULE_CACHE_PATH="$scratch/cache"
./tools/test.sh
xcodebuild -quiet -project QuietBrowse.xcodeproj -scheme QuietBrowse -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$scratch/Derived" \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic "$@" build
app="$scratch/Derived/Build/Products/Release/QuietBrowse.app"
codesign --verify --deep --strict --verbose=1 "$app"
for bundle in "$app" "$app"/Contents/PlugIns/*.appex; do
    manifest="$bundle/Contents/Resources/PrivacyInfo.xcprivacy"
    test "$(plutil -extract NSPrivacyTracking raw "$manifest")" = false
    binary="$bundle/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$bundle/Contents/Info.plist")"
    for arch in $(lipo -archs "$binary"); do
        codesign --display --arch "$arch" --entitlements - "$bundle" > "$scratch/entitlements"
        grep -q 'com.apple.security.app-sandbox' "$scratch/entitlements"
        if grep -Eq 'com\.apple\.security\.network\.' "$scratch/entitlements"; then
            echo "Unexpected network permission in $bundle ($arch)" >&2
            exit 1
        fi
        echo "Offline permissions verified for $(basename "$bundle") ($arch)"
    done
done
group=$(plutil -extract QuietRulesGroup raw "$app/Contents/Info.plist")
test -n "$group"
plugins=("$app"/Contents/PlugIns/*.appex)
test "${#plugins[@]}" = 1
plugin="${plugins[0]}"
test "$group" = "$(plutil -extract QuietRulesGroup raw "$plugin/Contents/Info.plist")"
/bin/bash tools/combine_rules.sh Extensions/Ads/blockerList.json Extensions/Privacy/blockerList.json "$scratch/expected.json"
cmp "$scratch/expected.json" "$plugin/Contents/Resources/blockerList.json"
build=$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
archive="QuietBrowse-$version-$build.zip"
ditto -c -k --keepParent --norsrc "$app" "$scratch/$archive"
ditto -x -k "$scratch/$archive" "$scratch/check"
codesign --verify --deep --strict "$scratch/check/QuietBrowse.app"
mkdir -p Build
mv "$scratch/$archive" "Build/$archive"
printf 'Verified Mac development build %s/Build/%s\n' "$PWD" "$archive"
