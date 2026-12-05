#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

usage() {
  printf '%s\n' 'Usage: bash harness/verify.sh quick [--coverage] | db | web'
}

case "${1:-}" in
  quick)
    if [[ $# -gt 2 || ( $# -eq 2 && ${2:-} != --coverage ) ]]; then
      usage >&2
      exit 2
    fi
    cd app
    flutter pub get --enforce-lockfile
    flutter analyze
    if [[ ${2:-} == --coverage ]]; then
      rm -f -- coverage/lcov.info
      flutter test --coverage
      python3 ../harness/flutter_coverage.py
    else
      flutter test
    fi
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
