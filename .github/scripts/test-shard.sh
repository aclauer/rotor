#!/usr/bin/env bash
# Runs one shard of the test files. Each shard gets every n-th file, so the
# shards have about the same number of files to compile.
# Usage: test-shard.sh <shard-index> <shard-count> [flutter test options]
set -euo pipefail

index="$1"
count="$2"
shift 2

files=()
while IFS= read -r file; do
  files+=("$file")
done < <(find test -name '*_test.dart' | sort | awk -v n="$count" -v i="$index" '(NR - 1) % n == i')
if ((${#files[@]} == 0)); then
  echo "No test files in shard $index of $count."
  exit 0
fi
echo "Shard $index of $count runs ${#files[@]} test files."
flutter test "$@" "${files[@]}"
