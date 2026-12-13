#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
if [[ "${1:-}" == "--pages" ]]; then
    xcrun swiftc -parse-as-library -O -module-cache-path "$scratch/cache" tests/PageBenchmark.swift -o "$scratch/pages"
    "$scratch/pages"
    exit
fi
xcrun swiftc -O -module-cache-path "$scratch/cache" \
    Extensions/Shared/RuleStore.swift App/FilterUpdates.swift tests/Performance.swift -o "$scratch/benchmark"
/usr/bin/time -l "$scratch/benchmark" "$@"
