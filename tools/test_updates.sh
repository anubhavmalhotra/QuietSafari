#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
if ! printenv CLANG_MODULE_CACHE_PATH >/dev/null; then export CLANG_MODULE_CACHE_PATH="$scratch/cache"; fi
xcrun swiftc -O -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    Extensions/Shared/RuleStore.swift App/FilterUpdates.swift tests/UpdateTests.swift -o "$scratch/updates"
"$scratch/updates" "$@"
