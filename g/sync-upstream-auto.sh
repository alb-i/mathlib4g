#!/usr/bin/env bash
#
# Run the full happy-path upstream sync described in README.md, stopping on any error:
#
#   1. g/sync-upstream.sh start       branch, merge upstream/master, rename READMEs back
#   2. g/sync-upstream.sh pr --ci     run g/ci.sh (incl. build) in g/sandbox.sh, push, open PR
#   3. gh pr merge <url> --merge      merge the PR with a merge commit (never squash or rebase)
#   4. g/release.py finish            update main, update and commit release notes, delete branch
#   5. git push origin main           publish main so the next sync can start
#   6. g/build-main.sh                warm .lake/build on main for future g/sandbox.sh runs
#
# Steps 3 (g/sandbox.sh lake build) and 4 (g/sandbox.sh g/ci.sh) of README.md are covered by
# `g/sync-upstream.sh pr --ci`, avoiding a redundant sandboxed build.
#
# Usage:
#   g/sync-upstream-auto.sh

set -euo pipefail

MAIN=main
SYNC=g/sync-upstream.sh

die() { echo "error: $*" >&2; exit 1; }
say() { echo "==> $*"; }
usage() { sed -n '3,16s/^# \{0,1\}//p' "$0"; }

main() {
  case ${1:-} in
    "") ;;
    -h | --help | help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac

  cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"

  command -v gh >/dev/null || die "GitHub CLI (gh) is not installed"
  gh auth status >/dev/null 2>&1 || die "gh is not logged in; run 'gh auth login'"

  say "Step 1: Starting upstream sync"
  "$SYNC" start

  local branch
  branch=$(git symbolic-ref -q --short HEAD) || die "not on a branch"
  if [ "$branch" = "$MAIN" ]; then
    say "Already up to date; nothing else to do."
    exit 0
  fi
  case $branch in
    sync/mathlib4-*) ;;
    *) die "unexpected branch '$branch' after '$SYNC start'" ;;
  esac

  say "Step 2: Running CI checks in the sandbox and opening the PR"
  "$SYNC" pr --ci

  local repo url
  # Always name the repository: with two remotes, gh could pick mathlib4 itself.
  repo=$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')
  url=$(gh pr list --repo "$repo" --head "$branch" --state open --json url --jq '.[0].url // empty')
  [ -n "$url" ] || die "could not find the open PR for $branch"

  say "Step 3: Merging PR $url"
  gh pr merge "$url" --merge

  say "Step 4: Updating $MAIN and release notes"
  g/release.py finish

  say "Step 5: Pushing $MAIN"
  git push origin "$MAIN"

  say "Step 6: Warming local .lake/build on $MAIN"
  g/build-main.sh

  say "Upstream sync complete."
}

# Read the whole script before running it, since the merge may change files under it.
main "$@"; exit
