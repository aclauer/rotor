#!/usr/bin/env bash
# Prints which kinds of files changed between two commits, as GitHub step
# outputs:
#   code=true    when any file other than documentation changed
#   native=true  when a file that can break the iOS build changed
# Usage: changed-files.sh <base> <head>
set -euo pipefail

base="$1"
head="$2"
files="$(git diff --name-only "$base" "$head")"

# Documentation can't change what the Dart checks or the builds see.
docs='(\.md$|^docs/|^LICENSE$)'
# Native code, dependencies, bundled assets and CI itself can break the iOS
# build in ways the Dart checks can't see.
native='^(ios/|android/|macos/|assets/|pubspec\.(yaml|lock)$|\.github/(workflows|actions)/)'

code=false
if grep -qvE "$docs" <<<"$files"; then
  code=true
fi
has_native=false
if grep -qE "$native" <<<"$files"; then
  has_native=true
fi

echo "Changed files:"
sed 's/^/  /' <<<"$files"
echo "code=$code native=$has_native"
{
  echo "code=$code"
  echo "native=$has_native"
} >>"${GITHUB_OUTPUT:-/dev/null}"
