#!/usr/bin/env bash
# Writes SHA256SUMS.txt for every file in a folder.
# Usage: bash scripts/make_checksums.sh [folder]   (default: dist)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="${1:-$ROOT/dist}"
cd "$DIR"
rm -f SHA256SUMS.txt
find . -maxdepth 2 -type f ! -name SHA256SUMS.txt -printf '%P\n' | sort | while read -r f; do
  sha256sum "$f"
done > SHA256SUMS.txt
cat SHA256SUMS.txt
