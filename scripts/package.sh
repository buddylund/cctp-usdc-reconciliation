#!/usr/bin/env sh
# Build the review/publication ZIP from committed files only (git archive), so caches,
# local results and anything untracked can never be included. Fails if a cache file is found.
set -eu
cd "$(dirname "$0")/.."
out="${1:-../cctp-usdc-reconciliation.zip}"
git diff --quiet && git diff --cached --quiet || { echo "Commit your changes first." >&2; exit 1; }
git archive --format=zip --prefix=cctp-usdc-reconciliation/ -o "$out" HEAD
if unzip -l "$out" | grep -E '__pycache__|\.pyc$|\.pytest_cache'; then
  echo "Cache files found in $out" >&2; exit 1
fi
echo "Wrote $out"
