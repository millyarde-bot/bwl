#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
first=${1:-0}
last=${2:-${1:-46}}
valid='^([0-9]|[1-3][0-9]|4[0-6])$'
if [[ $# -gt 2 || ! $first =~ $valid || ! $last =~ $valid ]] || (( first > last )); then
    echo "usage: $0 [first [last]]  # inclusive, 0..46" >&2
    exit 2
fi

# Build outside the package: no benchmark entry point or capabilities in bwl.
work=$(mktemp -d "${TMPDIR:-/tmp}/bwl-bench.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/ws"
cp -r *.blood package.lock c proto "$work/ws/"
cp tests/transport_bench/bench.blood.in "$work/ws/bench.blood"
(cd "$work/ws" && blood build --release bwl.transport_bench.main -o "$work/bench") >&2

# A fresh process per scenario keeps RSS deltas independent of earlier rows.
for ((i=first; i<=last; ++i)); do
    "$work/bench" "$i" "$work/socket"
done | awk 'NR == 1 || $1 != "name"'
