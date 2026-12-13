#!/bin/bash
# Offline suite. Uses the bundled lists, temporary WebKit stores and a local
# scheme handler. Never enable extensions or change Safari preferences.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$scratch/cache}"
python3 -B -m unittest discover -s tests -v
/bin/bash tools/combine_rules.sh Extensions/Ads/blockerList.json Extensions/Privacy/blockerList.json "$scratch/combined.json"
xcrun swift tools/validate.swift "$scratch/combined.json"
xcrun swiftc -O -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    Extensions/Shared/RuleStore.swift App/FilterUpdates.swift tests/WebKitTests.swift -o "$scratch/browser"
"$scratch/browser"
./tools/test_updates.sh
