#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

usage() {
  printf '%s\n' 'Usage: bash harness/verify.sh quick | db | web'
}

case "${1:-}" in
  quick)
    if [[ $# -ne 1 ]]; then usage >&2; exit 2; fi
    cd app
    flutter pub get --enforce-lockfile
    flutter analyze
    flutter test
    ;;
  db)
    if [[ $# -ne 1 ]]; then usage >&2; exit 2; fi
    exec python3 harness/db_isolation.py
    ;;
  web)
    if [[ $# -ne 1 ]]; then usage >&2; exit 2; fi
    exec python3 -m harness.web_e2e
    ;;
  -h|--help)
    usage
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
