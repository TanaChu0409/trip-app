#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

usage() {
  printf '%s\n' 'Usage: bash harness/verify.sh quick | db --disposable-local'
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
    if [[ $# -ne 2 || "$2" != --disposable-local ]]; then
      printf '%s\n' 'Database verification resets the running local stack. Use only with disposable data.' >&2
      usage >&2
      exit 2
    fi
    export DO_NOT_TRACK=1 SUPABASE_TELEMETRY_DISABLED=1
    supabase db reset --local --no-seed
    supabase test db --local
    supabase db lint --local --schema public --level warning --fail-on error
    ;;
  -h|--help)
    usage
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
