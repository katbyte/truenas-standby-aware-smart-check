#!/usr/bin/env bash
# Fails when iX have published a TrueNAS release, 25.10 or later, that tests/versions does not list yet, and names it.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
published=$(git ls-remote --tags https://github.com/truenas/middleware 'TS-*' | awk '{print $2}' | grep -v '\^{}' | sed 's|refs/tags/||' | grep -E '^TS-(25\.10|2[6-9]|[3-9][0-9])' | sort -V)
missing=$(comm -23 <(sort <<<"$published") <(grep -v '^#' "$here/versions" | awk '{print $1}' | sort))

if [ -n "$missing" ]; then
    echo "releases not in tests/versions yet:"
    echo "$missing"
    exit 1
fi

echo "tests/versions lists every release"
