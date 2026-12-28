#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

TMP_BIN="$(mktemp /tmp/zhiyue-update-tests.XXXXXX)"
trap 'rm -f "$TMP_BIN"' EXIT

swiftc \
  -parse-as-library \
  -warnings-as-errors \
  "$ROOT_DIR/Zhiyue/Services/AppUpdateCore.swift" \
  "$ROOT_DIR/scripts/test-update-core.swift" \
  -o "$TMP_BIN"

"$TMP_BIN"
