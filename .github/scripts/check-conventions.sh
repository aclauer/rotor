#!/usr/bin/env bash
# Checks the PR title and branch commits against CONTRIBUTING.md.
# Usage: PR_TITLE="..." PR_BODY="..." check-conventions.sh <base-sha> <head-sha>
#        check-conventions.sh --ai-credit-only <base-sha> <head-sha>
# --ai-credit-only runs just the AI credit checks on the commits, for commits
# that are already on main.
set -euo pipefail

ai_credit_only=false
if [[ "${1:-}" == "--ai-credit-only" ]]; then
  ai_credit_only=true
  shift
fi
base="$1"
head="$2"
errors=0

fail() {
  echo "::error::$1"
  errors=$((errors + 1))
}

# --- No AI co-authors (checked first) -------------------------------------
# Human and bot co-authors are fine; a co-author that names an AI tool is not.
ai_coauthor_pattern='claude|anthropic|openai|chatgpt|gpt|copilot|gemini|codex|codeium|cursor|devin|aider'
ai_pattern='claude|anthropic|openai|chatgpt|gpt-[0-9]|copilot|gemini|codex|codeium|cursor|devin|aider|\[bot\]'
attribution_pattern='(generated|written|created) (with|by) '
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
  if grep -iE '^[[:space:]]*co-authored-by:' <<<"$message" | grep -qiE "$ai_coauthor_pattern"; then
    fail "Commit $short has an AI co-author. AI co-authors are not allowed."
  fi
  if ((parents >= 2)) && [[ "$identities" == "$stack_bot"$'\n'"$stack_bot" ]]; then
    : # Allowed; the trailer and attribution checks still apply.
  elif grep -qiE "$ai_pattern" <<<"$identities"; then
    fail "Commit $short is authored or committed by an AI tool. AI authors are not allowed."
  fi
  if grep -qiE "$attribution_pattern" <<<"$message"; then
    fail "Commit $short has an AI attribution line. AI attribution is not allowed."
  fi
done < <(git rev-list "$base..$head")

if [[ "$ai_credit_only" == true ]]; then
  if ((errors > 0)); then
    echo "$errors commit(s) credit an AI tool. See CONTRIBUTING.md."
    exit 1
  fi
  echo "No AI credit found."
  exit 0
fi

# The PR title and body may become the squash commit message, so they follow
# the same AI credit rules as commits.
pr_text="${PR_TITLE:-}"$'\n'"${PR_BODY:-}"
if grep -iE '^[[:space:]]*co-authored-by:' <<<"$pr_text" | grep -qiE "$ai_coauthor_pattern"; then
  fail "The PR title or description has an AI co-author. AI co-authors are not allowed."
fi
if grep -iE "$attribution_pattern" <<<"$pr_text" | grep -qiE "$ai_coauthor_pattern"; then
  fail "The PR title or description has an AI attribution line. AI attribution is not allowed."
fi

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
# A commit GitHub made by squash-merging a pull request into this branch takes
# its message from that PR's title, which is checked by the PR title rules, so
# it skips the branch commit rules. It is recognized by GitHub's web-flow
# committer, a single parent, and a valid PR title ending in the PR's number.
is_pr_squash_merge() {
  local sha="$1"
  [[ "$(git log -1 --format='%cn <%ce>' "$sha")" == 'GitHub <noreply@github.com>' ]] || return 1
  (($(git log -1 --format=%p "$sha" | wc -w) == 1)) || return 1
  [[ "$(git log -1 --format=%s "$sha")" =~ ^(feat|fix|chore|perf):\ [^[:space:]].*\ \(#[0-9]+\)$ ]]
}

while read -r sha; do
  [[ -z "$sha" ]] && continue
  subject="$(git log -1 --format=%s "$sha")"
  # Co-author trailers are allowed, so they don't count as a body.
  body="$(git log -1 --format=%b "$sha" | grep -viE '^[[:space:]]*co-authored-by:' || true)"
  short="${sha:0:7}"
  is_pr_squash_merge "$sha" && continue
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
