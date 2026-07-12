#!/bin/sh
# Runs every pairs spec headless; any nonzero exit fails the run.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
for spec in "$root"/test/*_spec.lua; do
    echo "== ${spec##*/}"
    nvim --clean -l "$spec"
done
echo "pairs: all specs passed"
