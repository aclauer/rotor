#!/usr/bin/env bash
# Checks the PR title and branch commits against CONTRIBUTING.md.
# Usage: PR_TITLE="..." check-conventions.sh <base-sha> <head-sha>
set -euo pipefail

base="$1"
head="$2"
errors=0

fail() {
  echo "::error::$1"
  errors=$((errors + 1))
}

# --- No AI co-authors (checked first) -------------------------------------
ai_pattern='claude|anthropic|openai|chatgpt|gpt-[0-9]|copilot|gemini|codex|cursor|devin|\[bot\]'
# GitHub's automation account, which merges branches to keep the PR stack up
# to date, is not an AI tool. Its merge commits are allowed because squash
# merges drop them from main.
stack_bot='github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>'
while read -r sha; do
  [[ -z "$sha" ]] && continue
  short="${sha:0:7}"
  message="$(git log -1 --format=%B "$sha")"
  identities="$(git log -1 --format='%an <%ae>%n%cn <%ce>' "$sha")"
  parents="$(git log -1 --format=%p "$sha" | wc -w)"
  if grep -qiE '^[[:space:]]*co-authored-by:' <<<"$message"; then
    fail "Commit $short has a Co-authored-by trailer. Co-author trailers are not allowed."
  fi
  if ((parents >= 2)) && [[ "$identities" == "$stack_bot"$'\n'"$stack_bot" ]]; then
    : # Allowed; the trailer and attribution checks still apply.
  elif grep -qiE "$ai_pattern" <<<"$identities"; then
    fail "Commit $short is authored or committed by an AI tool. AI authors are not allowed."
  fi
  if grep -qiE '(generated|written|created) (with|by) ' <<<"$message"; then
    fail "Commit $short has an AI attribution line. AI attribution is not allowed."
  fi
done < <(git rev-list "$base..$head")

# Words allowed to be capitalized at the start of a PR description.
proper_nouns="Spotify Android Flutter Dart Apple GitHub Xcode Rotor Live"

# --- PR title -------------------------------------------------------------
title="${PR_TITLE:-}"
if [[ ! "$title" =~ ^(feat|fix|chore|perf):\ [^[:space:]].*$ ]]; then
  fail "PR title must be '<feat|fix|chore|perf>: <description>'. Got: '$title'"
else
  description="${title#*: }"
  first_word="${description%% *}"
  if [[ "$description" == *. ]]; then
    fail "PR title must not end with a period. Got: '$title'"
  fi
  if [[ "$first_word" =~ ^[A-Z] ]] \
    && [[ ! "$first_word" =~ ^[A-Z0-9]+$ ]] \
    && [[ " $proper_nouns " != *" $first_word "* ]]; then
    fail "PR title description must start lowercase unless it's a proper noun. Got: '$first_word'"
  fi
fi

# --- Branch commits -------------------------------------------------------
while read -r sha; do
  [[ -z "$sha" ]] && continue
  subject="$(git log -1 --format=%s "$sha")"
  body="$(git log -1 --format=%b "$sha")"
  short="${sha:0:7}"
  if [[ ! "$subject" =~ ^[A-Z] ]]; then
    fail "Commit $short must start with a capital letter: '$subject'"
  fi
  if [[ "$subject" == *. ]]; then
    fail "Commit $short must not end with a period: '$subject'"
  fi
  if [[ -n "${body//[[:space:]]/}" ]]; then
    fail "Commit $short must not have a body: '$subject'"
  fi
done < <(git rev-list --no-merges "$base..$head")

if ((errors > 0)); then
  echo "$errors problem(s) found. See CONTRIBUTING.md."
  exit 1
fi
echo "PR title and commits follow CONTRIBUTING.md."
