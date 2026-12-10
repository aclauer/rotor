#!/usr/bin/env bash
# Brings the open pull requests stacked on main up to date after a push to
# main.
#
# Each pull request based on main gets main merged into it. When the push is
# the squash merge of a pull request whose head the next one already contains,
# and main's tree equals that head's tree, main is merged with the ours
# strategy, which changes no files. Each pull request further up a stack then
# gets the branch below it merged in. A merge that conflicts is left to a
# person: the pull request gets a comment, the pull requests above it are left
# alone, and the run ends with a warning after handling the other stacks. A
# conflict isn't a fault in main, so it doesn't fail the run; errors in the
# update itself, such as a failed git command, API call or push, still do.
#
# Only pull requests whose head branch lives in this repository are touched.
#
# Usage: stack-update.sh [--dry-run] [--repo OWNER/NAME] [--main-sha SHA]
#                        [--prs-file FILE --merged-head SHA --merged-ref BRANCH]
#
#   --dry-run      Merge locally and print the plan, but push nothing and post
#                  no comments. Like every run, it fetches origin and prunes
#                  origin/* refs whose branches are gone.
#   --repo         Repository to read pull requests from. Defaults to
#                  $GITHUB_REPOSITORY.
#   --main-sha     Commit of main to bring the stacks up to. Defaults to
#                  origin/main.
#   --prs-file     Read the open pull requests from a JSON file shaped like the
#                  GitHub pulls API instead of calling GitHub. No comments are
#                  posted; they're printed instead. Without --dry-run the
#                  updated branches are still pushed to origin, so use it only
#                  with an origin that is safe to change.
#   --merged-head  With --prs-file: head commit of the pull request that the
#                  push to main squash-merged.
#   --merged-ref   With --prs-file: head branch of that pull request.
#
# Runs in a git repository whose `origin` remote is the repository above. All
# merges happen in a temporary worktree; the current checkout is left alone.
set -euo pipefail

bot_name='github-actions[bot]'
bot_email='41898282+github-actions[bot]@users.noreply.github.com'
msg_ours='Merge main after a pull request was squash-merged'
msg_main='Merge main to keep the branch up to date'
msg_below='Merge the branch below to keep the stack up to date'

dry_run=false
repo="${GITHUB_REPOSITORY:-}"
main_sha=''
prs_file=''
merged_head=''
merged_ref=''
merged_number=''

while (($# > 0)); do
  case "$1" in
    --dry-run) dry_run=true ;;
    --repo) repo="$2"; shift ;;
    --main-sha) main_sha="$2"; shift ;;
    --prs-file) prs_file="$2"; shift ;;
    --merged-head) merged_head="$2"; shift ;;
    --merged-ref) merged_ref="$2"; shift ;;
    -h | --help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

if [[ -z "$repo" ]]; then
  echo "Pass --repo or set GITHUB_REPOSITORY." >&2
  exit 2
fi

git fetch --quiet --no-tags --prune origin '+refs/heads/*:refs/remotes/origin/*'
main_sha="$(git rev-parse --verify "${main_sha:-origin/main}^{commit}")"

work="$(mktemp -d)"
tree_dir="$work/tree"
cleanup() {
  git worktree remove --force "$tree_dir" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
git worktree add --quiet --detach "$tree_dir" "$main_sha"
mkdir -p "$work/state"

wt() { git -C "$tree_dir" "$@"; }
is_ancestor() { git merge-base --is-ancestor "$1" "$2"; }
tree_of() { git rev-parse "$1^{tree}"; }

failed=false
conflicted=false

# --- Open pull requests ---------------------------------------------------
# One line per pull request: number, base branch, head branch, head repo.
pr_filter='.[] | [.number, .base.ref, .head.ref, (.head.repo.full_name // "")] | @tsv'
if [[ -n "$prs_file" ]]; then
  jq -r "$pr_filter" "$prs_file" >"$work/prs.tsv"
else
  gh api --paginate "repos/$repo/pulls?state=open&per_page=100" --jq "$pr_filter" >"$work/prs.tsv"
fi
sort -n -o "$work/prs.tsv" "$work/prs.tsv"

pr_field() { awk -F'\t' -v n="$1" -v f="$2" '$1 == n { print $f }' "$work/prs.tsv"; }
children_of() {
  awk -F'\t' -v b="$1" -v r="$repo" '$2 == b && $4 == r { print $1 }' "$work/prs.tsv"
}

# --- The pull request this push merged, if any ----------------------------
if [[ -z "$prs_file" ]]; then
  merged="$(gh api "repos/$repo/commits/$main_sha/pulls" \
    | jq -r --arg sha "$main_sha" '
        [.[] | select(.merged_at != null and .base.ref == "main"
                      and .merge_commit_sha == $sha)]
        | first // empty | [.number, .head.sha, .head.ref] | @tsv')"
  if [[ -n "$merged" ]]; then
    IFS=$'\t' read -r merged_number merged_head merged_ref <<<"$merged"
    # The merged branch may already be deleted; GitHub keeps its head here.
    if ! git cat-file -e "$merged_head^{commit}" 2>/dev/null; then
      git fetch --quiet --no-tags origin "refs/pull/$merged_number/head" || true
    fi
  fi
fi
if [[ -n "$merged_head" ]] && ! git cat-file -e "$merged_head^{commit}" 2>/dev/null; then
  echo "Commit $merged_head of the merged pull request isn't available; using normal merges."
  merged_head=''
fi

# --- Reporting ------------------------------------------------------------
record() { # number action detail
  printf '| #%s | `%s` | %s | %s |\n' "$1" "$(pr_field "$1" 3)" "$2" "$3" >>"$work/rows.md"
  touch "$work/state/listed_$1"
}

# Comments once per head commit of the pull request, so a pull request left in
# conflict isn't commented on again until someone pushes to it.
comment_conflict() { # number head source-label files
  local number="$1" head="$2" label="$3" files="$4"
  local marker="<!-- stack-update conflict pr=$number head=$head -->"
  local body existing
  body="$marker
Merging $label into this branch to bring it up to date with main (${main_sha:0:7}) conflicts in these files:

$(sed 's/.*/- `&`/' <<<"$files")

A person must resolve this conflict and push the result. The pull requests stacked on this one weren't updated."
  if $dry_run || [[ -n "$prs_file" ]]; then
    echo "Would comment on #$number:"
    sed 's/^/    /' <<<"$body"
    return
  fi
  existing="$(gh api --paginate "repos/$repo/issues/$number/comments" --jq '.[].body')" || return 1
  if grep -qF "$marker" <<<"$existing"; then
    return
  fi
  gh api --silent "repos/$repo/issues/$number/comments" -f body="$body"
}

block_above() { # number blocker
  local child
  for child in $(children_of "$(pr_field "$1" 3)"); do
    [[ -e "$work/state/listed_$child" ]] && continue
    record "$child" 'not updated' "blocked by #$2 below"
    block_above "$child" "$2"
  done
}

# --- Updating -------------------------------------------------------------
# Merges $source into pull request $number with the given strategy and pushes
# the result. Prints the new head; returns non-zero after recording a failure.
merge_and_push() { # number source label strategy message
  local number="$1" source="$2" label="$3" strategy="$4" message="$5"
  local ref head before files
  ref="$(pr_field "$number" 3)" || return 1
  head="$(git rev-parse "origin/$ref")" || return 1
  wt checkout --quiet --detach "$head" || return 1
  before="$(tree_of "$head")" || return 1
  if ! wt -c user.name="$bot_name" -c user.email="$bot_email" \
    merge --quiet --no-ff --no-edit -s "$strategy" -m "$message" "$source" >/dev/null 2>&1; then
    files="$(wt diff --name-only --diff-filter=U)" || files=''
    wt merge --abort >/dev/null 2>&1 || wt reset --quiet --hard "$head" || return 1
    record "$number" '**conflict**' "merging $label conflicts in ${files//$'\n'/, }; a person must resolve it"
    # Runs in a subshell, so the outcome is passed back through files.
    touch "$work/state/conflict_$number"
    if ! comment_conflict "$number" "$head" "$label" "${files:-(no files listed)}" >&2; then
      echo "Couldn't comment on #$number." >&2
      touch "$work/state/error"
    fi
    return 1
  fi
  if [[ "$strategy" == ours && "$(wt rev-parse 'HEAD^{tree}')" != "$before" ]]; then
    record "$number" '**error**' 'the ours merge changed files; nothing pushed'
    return 1
  fi
  if $dry_run; then
    echo "Would push $(wt rev-parse --short HEAD) to $ref" >&2 || return 1
  elif ! wt push --quiet origin "HEAD:refs/heads/$ref" >&2; then
    record "$number" '**push failed**' "the branch may have moved, or the token may lack a permission the change needs"
    return 1
  fi
  wt rev-parse HEAD || return 1
}

# Marks the run as conflicted or failed after merge_and_push fails.
note_failure() { # number
  if [[ -e "$work/state/conflict_$1" ]]; then
    conflicted=true
  else
    failed=true
  fi
}

# Updates pull request $number from $source (main, or the new head of the
# branch below), then the pull requests stacked on it.
update() { # number source is-root
  local number="$1" source="$2" is_root="$3"
  local ref head new='' child verb
  [[ -e "$work/state/listed_$number" ]] && return
  ref="$(pr_field "$number" 3)"
  head="$(git rev-parse --verify --quiet "origin/$ref" || true)"
  if [[ -z "$head" ]]; then
    record "$number" '**error**' "branch \`$ref\` not found"
    failed=true
    block_above "$number" "$number"
    return
  fi
  verb='would be'
  $dry_run || verb='was'

  if is_ancestor "$source" "$head"; then
    record "$number" 'skipped' 'already up to date'
    new="$head"
  elif $is_root && [[ -n "$merged_head" ]] \
    && [[ "$(tree_of "$main_sha")" == "$(tree_of "$merged_head")" ]] \
    && is_ancestor "$merged_head" "$head"; then
    if new="$(merge_and_push "$number" "$source" main ours "$msg_ours")"; then
      record "$number" 'ours-merge' "main $verb merged without changing files (${new:0:7})"
    else
      new=''
      note_failure "$number"
    fi
  else
    local message="$msg_below" what="\`$(pr_field "$number" 2)\`"
    if $is_root; then message="$msg_main"; what='main'; fi
    if new="$(merge_and_push "$number" "$source" "$what" ort "$message")"; then
      record "$number" 'merged' "$what $verb merged (${new:0:7})"
    else
      new=''
      note_failure "$number"
    fi
  fi

  if [[ -z "$new" ]]; then
    block_above "$number" "$number"
    return
  fi
  for child in $(children_of "$ref"); do
    update "$child" "$new" false
  done
}

roots="$(children_of main)"
# A pull request stacked on the merged one may not have been retargeted yet.
if [[ -n "$merged_ref" && "$merged_ref" != main ]]; then
  roots="$roots $(children_of "$merged_ref")"
fi
for number in $roots; do
  update "$number" "$main_sha" true
done

while IFS=$'\t' read -r number _ _ head_repo; do
  [[ -e "$work/state/listed_$number" ]] && continue
  if [[ "$head_repo" != "$repo" ]]; then
    record "$number" 'skipped' 'head branch is in a fork'
  else
    record "$number" 'skipped' 'not stacked on main'
  fi
done <"$work/prs.tsv"

# --- Summary --------------------------------------------------------------
{
  echo "## Stack update for main at ${main_sha:0:7}"
  echo
  if [[ -n "$merged_head" ]]; then
    echo "Squash-merged pull request: ${merged_number:+#$merged_number }\`$merged_ref\` (head ${merged_head:0:7})."
  else
    echo "This push isn't the squash merge of a pull request, so pull requests on main get normal merges."
  fi
  if $dry_run; then
    echo
    echo "Dry run: nothing was pushed and no comments were posted."
  fi
  echo
  if [[ -s "$work/rows.md" ]]; then
    echo '| PR | Branch | Action | Detail |'
    echo '| --- | --- | --- | --- |'
    cat "$work/rows.md"
  else
    echo 'No open pull requests.'
  fi
} >"$work/summary.md"

cat "$work/summary.md"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  cat "$work/summary.md" >>"$GITHUB_STEP_SUMMARY"
fi

if $conflicted; then
  echo "::warning::At least one pull request has a merge conflict that a person must resolve. See the summary."
fi
if $failed || [[ -e "$work/state/error" ]]; then
  echo "::error::The stack update hit an error, so some pull requests may not be up to date. See the summary and the log."
  exit 1
fi
