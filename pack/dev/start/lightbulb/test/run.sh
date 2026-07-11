#!/bin/sh
# Run every spec in its own headless nvim; fail fast on the first red spec.
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
for spec in "$root"/test/*_spec.lua; do
    echo "==> $(basename "$spec")"
    nvim --clean -l "$spec"
done
echo "ALL SPECS PASSED"
