#!/bin/sh
# Runs every *_spec.lua in its own headless nvim; nonzero exit on failure.
dir=$(cd "$(dirname "$0")" && pwd)
status=0
for spec in "$dir"/*_spec.lua; do
    echo "==> $(basename "$spec")"
    if ! nvim --clean -l "$spec"; then
        status=1
    fi
done
if [ "$status" -eq 0 ]; then
    echo "ALL SPECS PASSED"
fi
exit $status
