#!/usr/bin/env bash
set -euo pipefail

test_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
failed=0
for test in "$test_dir"/*_test.sql; do
  printf '\nRunning %s\n' "${test##*/}"
  psql --no-psqlrc --set=ON_ERROR_STOP=1 \
    "postgresql://postgres:postgres@127.0.0.1:${PGPORT:-54322}/postgres" --file="$test" || failed=1
done
exit "$failed"
