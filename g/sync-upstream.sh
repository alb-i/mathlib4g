#!/usr/bin/env bash
#
# Bring new mathlib4 changes into the mathlib4g fork, on a branch, via a PR.
#
#   g/sync-upstream.sh start      new branch, undo the README renaming, merge upstream/master
#   g/sync-upstream.sh continue   after resolving conflicts: finish the merge, redo the renaming
#   g/sync-upstream.sh pr         collapse the branch into one merge commit, push it, open the PR
#   g/sync-upstream.sh pr --ci    the same, but only if all checks of g/ci.sh pass
#
# `start` runs `continue` by itself if there are no conflicts, or only ones in import lists such as
# Mathlib.lean, or in docs/references.bib, that it can resolve.
# Nothing from upstream is run, except by `pr --ci`, which runs the checks in g/sandbox.sh.
# The procedure is described in the fork's README.md.

set -euo pipefail

UPSTREAM=upstream/master
MAIN=main
PREFIX=sync/mathlib4
ME=g/sync-upstream.sh
# Paths that belong to the fork. Whatever upstream has there is ignored, in any upper and lower
# case, since macOS doesn't tell g/ and G/ apart.
OWN=(g FORK-README.md MATHLIB-README.md)
OWN_ANY_CASE=("${OWN[@]/#/:(top,icase)}")

die() { echo "error: $*" >&2; exit 1; }
say() { echo "==> $*"; }
# shellcheck source=g/import-lists.sh
source "$(dirname "$0")/import-lists.sh"

usage() { sed -n '3,13s/^# \{0,1\}//p' "$0"; }

merging() { git rev-parse -q --verify MERGE_HEAD >/dev/null; }
has_file() { git cat-file -e "HEAD:$1" 2>/dev/null; }

require_clean() {
  [ -z "$(git status --porcelain --untracked-files=no)" ] ||
    die "there are uncommitted changes; commit or stash them first"
}

require_sync_branch() {
  branch=$(git symbolic-ref -q --short HEAD) || die "not on a branch"
  case $branch in
    "$PREFIX"-*) ;;
    *) die "on '$branch', not on a $PREFIX-... branch; run 'start' first" ;;
  esac
}

# Print a commit on top of upstream in which the fork's own paths are as in HEAD. Both sides of the
# merge then agree on them, so git keeps them, and upstream's versions never get into the working
# tree, where they could be run. This also holds if upstream deletes files there.
upstream_without_own_paths() (
  set -e # bash turns it off inside $(...)
  GIT_INDEX_FILE=$(git rev-parse --absolute-git-dir)/sync-upstream-index
  export GIT_INDEX_FILE
  trap 'rm -f "$GIT_INDEX_FILE" "$GIT_INDEX_FILE.lock"' EXIT
  git read-tree "$UPSTREAM"
  git ls-files -z -- "${OWN_ANY_CASE[@]}" | git update-index -z --force-remove --stdin
  git ls-tree -r -z HEAD -- "${OWN[@]}" | git update-index -z --index-info
  tree=$(git write-tree)
  git commit-tree "$tree" -p "$UPSTREAM" -m "sync: mathlib4 master, but with the fork's own paths"
)

cmd_start() {
  [ "$(git symbolic-ref -q --short HEAD)" = "$MAIN" ] || die "switch to $MAIN first"
  require_clean
  if ! has_file README.md || ! has_file MATHLIB-README.md || has_file FORK-README.md; then
    die "expected README.md and MATHLIB-README.md, and no FORK-README.md, on $MAIN"
  fi

  say "Fetching origin/$MAIN and $UPSTREAM"
  git fetch origin "$MAIN"
  git fetch upstream master
  [ "$(git rev-parse HEAD)" = "$(git rev-parse "origin/$MAIN")" ] ||
    die "$MAIN and origin/$MAIN differ; pull or push first"
  if git merge-base --is-ancestor "$UPSTREAM" HEAD; then
    say "Already up to date with $UPSTREAM"
    return
  fi

  local branch
  branch=$PREFIX-$(date +%Y-%m-%d)
  git switch --no-track -c "$branch"

  say "Undoing the README renaming"
  git mv README.md FORK-README.md
  git mv MATHLIB-README.md README.md
  git commit -q -m "sync: give mathlib's README its upstream name"

  say "Merging $(git rev-list --count "HEAD..$UPSTREAM") upstream commits"
  local ignored theirs
  ignored=$(git ls-tree -r --name-only "$UPSTREAM" | grep -iE "^($(IFS='|'; echo "${OWN[*]}"))(/|\$)" || true)
  [ -z "$ignored" ] || say "Ignoring upstream's version of the fork's own paths:
$ignored"
  theirs=$(upstream_without_own_paths)
  # Don't commit yet: git can merge references.bib wrongly without reporting a conflict.
  git merge --no-ff --no-commit -m "Merge mathlib4 master" "$theirs" || merging ||
    die "git could not start the merge (see above). Fix the cause, then start over:
  git switch $MAIN && git branch -D $branch && $ME start"

  # Should never happen, but nothing from g/ may run otherwise.
  if ! git diff --quiet HEAD -- "${OWN_ANY_CASE[@]}"; then
    git merge --abort
    die "the merge changed the fork's own paths (${OWN[*]}), so it was undone"
  fi

  # `mk_all` would do this too, but it is upstream's code.
  say "Regenerating Mathlib.lean and the like"
  update_import_lists MERGE_HEAD
  say "Merging docs/references.bib entry by entry"
  local bib_ok=true
  g/merge-bib.py || bib_ok=false
  if $bib_ok && [ -z "$(git diff --name-only --diff-filter=U)" ]; then
    cmd_continue
    return
  fi

  cat <<EOF

These files still have conflicts:
$(git diff --name-only | sort -u | sed 's/^/  /')
Resolve them, 'git add' the files, then run:
  $ME continue
To give up instead:
  git merge --abort && git switch $MAIN && git branch -D $branch
EOF
  exit 1
}

cmd_continue() {
  local branch unmerged markers
  require_sync_branch

  if merging; then
    unmerged=$(git diff --name-only --diff-filter=U)
    [ -z "$unmerged" ] || die "still unresolved (fix, then 'git add'):
$unmerged"
    markers=$(git grep --cached -nE '^(<<<<<<<|>>>>>>>)( |$)' || true)
    [ -z "$markers" ] || die "conflict markers left in staged files:
$markers"
    git diff --quiet || die "there are unstaged changes; 'git add' them first"
    update_import_lists MERGE_HEAD # Files may have been added or deleted since 'start'.
    say "Committing the merge"
    git commit -q --no-edit
  fi

  require_clean
  if has_file FORK-README.md; then
    [ "$(git rev-list --first-parent --merges --count "$MAIN..HEAD")" -gt 0 ] ||
      die "upstream has not been merged yet; run: git merge --no-ff --no-edit $UPSTREAM"
    say "Redoing the README renaming"
    git mv README.md MATHLIB-README.md
    git mv FORK-README.md README.md
    git commit -q -m "sync: give the fork's README its name back"
  fi

  cat <<EOF

Upstream is merged. Now build in a sandbox, and commit any fixes to this branch:
  g/sandbox.sh lake build
Then open the PR, with or without running mathlib's CI checks first:
  $ME pr --ci
  $ME pr
EOF
}

cmd_pr() {
  local branch base up old new repo count msg url
  require_sync_branch
  ! merging || die "a merge is in progress; finish it with '$ME continue'"
  require_clean
  if ! has_file README.md || ! has_file MATHLIB-README.md || has_file FORK-README.md; then
    die "the README renaming has not been redone; run '$ME continue'"
  fi

  git fetch -q origin "$MAIN"
  base=$(git rev-parse "origin/$MAIN")
  # Collapsing onto a newer main would silently revert whatever was added to it.
  git merge-base --is-ancestor "$base" HEAD ||
    die "origin/$MAIN has new commits; run 'git merge origin/$MAIN', then try again"
  # The newest upstream commit in this branch, even if upstream was fetched again since.
  up=$(git merge-base HEAD "$UPSTREAM")
  ! git merge-base --is-ancestor "$up" "$base" ||
    die "this branch has no upstream commits that $MAIN lacks"

  local own=(":(top,icase)g" ":(top,icase)FORK-README.md" ":(top,icase)README.md")
  git diff --quiet "$base" HEAD -- "${own[@]}" ||
    die "this branch changes the fork's own files, which may only change on $MAIN itself:
$(git diff --stat "$base" HEAD -- "${own[@]}")
To undo that: git restore --source=origin/$MAIN --staged --worktree -- g README.md && git commit"

  if [ "${1:-}" = --ci ]; then
    say "Running mathlib's CI checks in a sandbox"
    g/sandbox.sh g/ci.sh || die "some checks failed, so nothing was pushed. Commit fixes and run '$ME pr --ci'
again, or open the PR anyway with '$ME pr'"
  fi

  count=$(git rev-list --count "$base..$up")
  msg="Merge mathlib4 master ($(git show -s --format=%cs "$up"), $(git rev-parse --short=10 "$up"))"

  # One commit with the branch's final contents and two parents: main and upstream. Unlike a
  # squash, this keeps upstream's history, which the next sync needs.
  old=$(git rev-parse HEAD)
  if [ "$(git show -s --format=%P HEAD)" != "$base $up" ]; then
    new=$(git commit-tree "HEAD^{tree}" -p "$base" -p "$up" -m "$msg")
    git reset -q --soft "$new"
    say "Collapsed the branch into one merge commit (before: $old)"
  fi

  say "Pushing $branch"
  git push --force-with-lease -u origin "$branch"

  # Always name the repository: with two remotes, gh could pick mathlib4 itself.
  repo=$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')
  url=$(gh pr list --repo "$repo" --head "$branch" --state open --json url --jq '.[].url')
  if [ -z "$url" ]; then
    url=$(gh pr create --repo "$repo" --base "$MAIN" --head "$branch" --title "$msg" \
      --body "Brings in $count commits from mathlib4's \`master\`.

**Use \"Create a merge commit\", not \"Squash and merge\" or \"Rebase and merge\".** The branch is already collapsed into a single merge commit, and the other two methods would drop its link to upstream's history, so later syncs would run into the same conflicts again.")
  fi

  cat <<EOF

PR: $url
Merge it with a merge commit (never squash or rebase):
  gh pr merge $url --merge
Then update $MAIN and the release notes:
  g/release.py finish
EOF
}

main() {
  case $* in
    start | continue | pr | "pr --ci")
      cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
      "cmd_$1" "${@:2}"
      ;;
    -h | --help | help) usage ;;
    *) usage >&2; exit 2 ;;
  esac
}

# Read the whole script before running it, since the merge may change files under it.
main "$@"; exit
