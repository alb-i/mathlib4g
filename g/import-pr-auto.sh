#!/usr/bin/env bash
#
# Run the full happy-path import of a mathlib4 PR, stopping on any error:
#
#   1. g/import-pr.sh start <num>     create branch and apply the PR's changes
#   2. git show                       let you inspect the imported commit
#   3. prompt to continue             abort unless you confirm
#   4. g/sandbox.sh lake build        build the PR in a sandbox
#   5. g/import-pr.sh pr --ci         run CI checks in the sandbox, push, open PR
#   6. gh pr merge <url> --rebase     rebase-merge the PR into main
#   7. g/release.py finish            update main, update release notes, delete branch
#   8. git push origin main           publish main
#
# Usage:
#   g/import-pr-auto.sh [--any-file] [--any-code] <PR-number>

set -euo pipefail

MAIN=main
IMPORT=g/import-pr.sh

die() { echo "error: $*" >&2; exit 1; }
say() { echo "==> $*"; }
usage() { sed -n '3,15s/^# \{0,1\}//p' "$0"; }

main() {
  local start_opts=() number=""
  while [ $# -gt 0 ]; do
    case $1 in
      -h | --help | help) usage; exit 0 ;;
      --any-file | --any-code) start_opts+=("$1") ;;
      --) shift; break ;;
      -*) die "unknown option '$1'" ;;
      *) [ -z "$number" ] || die "expected a single PR number"; number=$1 ;;
    esac
    shift
  done
  if [ $# -gt 0 ]; then
    [ -z "$number" ] && [ $# -eq 1 ] || die "expected a single PR number"
    number=$1
  fi
  if [ -z "$number" ]; then
    usage >&2
    exit 2
  fi
  [[ $number =~ ^#?([0-9]+)$ ]] || die "give the number of a mathlib4 PR (e.g. 12345)"
  number=${BASH_REMATCH[1]}

  cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"

  command -v gh >/dev/null || die "GitHub CLI (gh) is not installed"
  gh auth status >/dev/null 2>&1 || die "gh is not logged in; run 'gh auth login'"

  say "Step 1: Starting import of mathlib4 PR $number"
  "$IMPORT" start ${start_opts[@]+"${start_opts[@]}"} "$number"

  local branch
  branch=$(git symbolic-ref -q --short HEAD) || die "not on a branch"
  if [ "$branch" = "$MAIN" ]; then
    say "Already up to date; nothing else to do."
    exit 0
  fi
  [ "$branch" = "import/mathlib4-pr-$number" ] ||
    die "unexpected branch '$branch' after '$IMPORT start'"

  say "Step 2: Showing imported changes (close pager to continue)"
  git show

  say "Step 3: Confirming import"
  local reply
  read -r -p "Continue with sandbox build, CI PR, merge, release notes, and push? [y/N] " reply
  case $reply in
    [yY] | [yY][eE][sS]) ;;
    *)
      die "aborted; leaving branch $branch as is (to remove: git switch $MAIN && git branch -D $branch)"
      ;;
  esac

  say "Step 4: Building in the sandbox"
  g/sandbox.sh lake build

  say "Step 5: Running CI checks in the sandbox and opening the PR"
  "$IMPORT" pr --ci

  local repo url
  # Always name the repository: with two remotes, gh could pick mathlib4 itself.
  repo=$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')
  url=$(gh pr list --repo "$repo" --head "$branch" --state open --json url --jq '.[0].url // empty')
  [ -n "$url" ] || die "could not find the open PR for $branch"

  say "Step 6: Merging PR $url (with rebase)"
  gh pr merge "$url" --rebase

  say "Step 7: Updating $MAIN and release notes"
  g/release.py finish

  say "Step 8: Pushing $MAIN"
  git push origin "$MAIN"

  say "Import of mathlib4 PR $number complete."
}

main "$@"; exit
