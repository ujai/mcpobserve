#!/usr/bin/env bash
# Full local verifier for mcpobserve's focused harness.
# Keeps the project promise: stdlib-only Go, static binary, protocol stdout untouched.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

run() {
  printf '\n>> %s\n' "$*"
  "$@"
}

require() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'missing required command: %s\n' "$1" >&2
    exit 127
  fi
}

require go
require make
require curl

run make test
run go test -race ./...
run make vet
run make smoke
run make build

printf '\n>> zero-dependency check\n'
mods="$(go list -m all)"
printf '%s\n' "$mods"
if [ "$(printf '%s\n' "$mods" | wc -l)" -ne 1 ]; then
  printf 'FAIL: go.mod has external module dependencies\n' >&2
  exit 1
fi
printf 'PASS: only root module listed\n'

printf '\n>> static binary check\n'
if command -v ldd >/dev/null 2>&1; then
  ldd_out="$(ldd ./bin/mcpobserve 2>&1 || true)"
  if printf '%s\n' "$ldd_out" | grep -q 'not a dynamic executable'; then
    printf 'PASS: ldd reports not a dynamic executable\n'
  else
    printf '%s\n' "$ldd_out"
    printf 'FAIL: binary appears dynamically linked\n' >&2
    exit 1
  fi
else
  require file
  file ./bin/mcpobserve
  printf 'SKIP: ldd unavailable; inspected with file only\n'
fi

printf '\nmcpobserve safe verification passed\n'
