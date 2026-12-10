#!/usr/bin/env bash
# Runs one shard of the test files. Each test file compiles separately, and
# bigger files take longer, so the files are spread over the shards by size:
# biggest first, each to the shard with the fewest bytes so far.
# Usage: test-shard.sh <shard-index> <shard-count> [flutter test options]
set -euo pipefail

index="$1"
count="$2"
shift 2

files=()
while IFS= read -r file; do
  files+=("$file")
done < <(
  find test -name '*_test.dart' -exec wc -c {} + \
    | awk '$2 != "total" { print $1, $2 }' \
    | sort -k1,1nr -k2,2 \
    | awk -v n="$count" -v i="$index" '
        {
          best = 0
          for (s = 1; s < n; s++) if (load[s] < load[best]) best = s
          load[best] += $1
          if (best == i) print $2
        }' \
    | sort
)
if ((${#files[@]} == 0)); then
  echo "No test files in shard $index of $count."
  exit 0
fi
echo "Shard $index of $count runs ${#files[@]} test files."
flutter test "$@" "${files[@]}"
