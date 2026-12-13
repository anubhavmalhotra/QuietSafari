#!/bin/bash
# Join the two minified JSON arrays without decoding 100k rules at build time.
set -euo pipefail
export LC_ALL=C
ads=$1
privacy=$2
output=$3
for file in "$ads" "$privacy"; do
    test "$(head -c 1 "$file")" = '['
    test "$(tail -c 1 "$file")" = ']'
done
{
    head -c "$(($(stat -f %z "$ads") - 1))" "$ads"
    printf ','
    tail -c +2 "$privacy"
} > "$output"
