#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
mkdir -p "$DIST"

rm -f "$DIST/codeshape.koplugin.zip"
(cd "$ROOT" && zip -q -r "$DIST/codeshape.koplugin.zip" codeshape.koplugin LICENSE README.md)
ls -lh "$DIST/codeshape.koplugin.zip"
