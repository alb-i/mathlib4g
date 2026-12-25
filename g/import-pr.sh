#!/usr/bin/env bash
#
# Bring the changes of a pull request into the mathlib4g fork, as one commit. The PR can be one of
# mathlib4, or one that somebody opened in the fork itself.
#
#   g/import-pr.sh start 12345   new branch with the changes of a mathlib4 PR on top of main
#   g/import-pr.sh start URL     the same for the URL of a PR of mathlib4 or of the fork
#   g/import-pr.sh continue      after resolving conflicts: commit the changes
#   g/import-pr.sh merge         collapse the branch into one commit, put it on the local main, and
#                                add it to the release notes
#   g/import-pr.sh pr            collapse the branch into one commit, push it, open a PR in the fork
#
# `start` runs nothing from the PR. It stops if the PR changes files outside mathlib's sources and
# docs, or if they have code that runs during the build, such as macros. After reading that, use
# `start --any-file 12345` or `start --any-code 12345` (or both options) to go on.
# `merge` and `pr` build the library in a sandbox (g/sandbox.sh), and stop if anything in it uses
# `sorry` or a nonstandard axiom. `merge --ci` and `pr --ci` also run all other checks of g/ci.sh.
# The commit names the PR's authors and links to the PR.
# The fork's own files (g/ and README.md) never change this way, only by commits made on main.
# The procedure is described in the fork's README.md.

set -euo pipefail

MATHLIB=leanprover-community/mathlib4
UPSTREAM=upstream/master
MAIN=main
ME=g/import-pr.sh
# The fork's own files. The PR's version of them is ignored, in any upper and lower case, since
# macOS doesn't tell g/ and G/ apart. A change to mathlib's README goes to MATHLIB-README.md.
OWN_ANY_CASE=(":(top,icase)g" ":(top,icase)FORK-README.md" ":(top,icase)MATHLIB-README.md")
# The ones among them that must be the same as on main in the end.
KEEP=(":(top,icase)g" ":(top,icase)FORK-README.md" ":(top,icase)README.md")
# Everything else can contain scripts, build settings or editor settings.
SOURCES='^((Mathlib|MathlibTest|Archive|Counterexamples|Wanted)(/|\.lean$)|docs/|MATHLIB-README\.md$|scripts/[^/]*\.(json|txt)$)'

die() { echo "error: $*" >&2; exit 1; }
say() { echo "==> $*"; }
# shellcheck source=g/import-lists.sh
source "$(dirname "$0")/import-lists.sh"

usage() { sed -n '3,21s/^# \{0,1\}//p' "$0"; }

require_clean() {
  [ -z "$(git status --porcelain --untracked-files=no)" ] ||
    die "there are uncommitted changes; commit or stash them first"
}

require_no_markers() {
  local markers
  markers=$(git grep --cached -nE '^(<<<<<<<|>>>>>>>)( |$)' || true)
  [ -z "$markers" ] || die "conflict markers left in these files:
$markers"
}

# Set the variables for a PR of `mathlib4` or of the `mathlib4g` fork ($1) with number $2.
# (The callers declare them as local, except for these two.)
FORK=""
REPO=""
set_pr() {
  # Always name the repository: with two remotes, gh could pick mathlib4 itself.
  FORK=$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')
  kind=$1 number=$2 branch=import/$1-pr-$2 source_ref=refs/$1-pr/$2
  if [ "$kind" = mathlib4 ]; then REPO=$MATHLIB; else REPO=$FORK; fi
}

require_import_branch() {
  branch=$(git symbolic-ref -q --short HEAD) || die "not on a branch"
  [[ $branch =~ ^import/(mathlib4g?)-pr-([0-9]+)$ ]] ||
    die "on '$branch', not on an import/... branch; run 'start' first"
  set_pr "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
}

# The fork's own files may only change by commits made on main.
require_own_files() { # the commit to compare with
  git diff --quiet "$1" HEAD -- "${KEEP[@]}" ||
    die "this branch changes the fork's own files, which may only change on $MAIN itself:
$(git diff --stat "$1" HEAD -- "${KEEP[@]}")
To undo that: git restore --source=$1 --staged --worktree -- g README.md && git commit"
}

# Print a tree with the contents of commit $1, but with the fork's own files as in HEAD. In a
# mathlib4 PR, mathlib's README gets the name it has in the fork.
in_fork_layout() (
  set -e # bash turns it off inside $(...)
  GIT_INDEX_FILE=$(git rev-parse --absolute-git-dir)/import-pr-index
  export GIT_INDEX_FILE
  trap 'rm -f "$GIT_INDEX_FILE" "$GIT_INDEX_FILE.lock"' EXIT
  git read-tree "$1"
  git ls-files -z -- "${OWN_ANY_CASE[@]}" ":(top,icase)README.md" |
    git update-index -z --force-remove --stdin
  git ls-tree -r -z HEAD -- g README.md | git update-index -z --index-info
  if [ "$kind" = mathlib4 ]; then
    git ls-tree "$1" -- README.md | sed $'s/\tREADME\\.md$/\tMATHLIB-README.md/'
  else
    git ls-tree HEAD -- MATHLIB-README.md
  fi | git update-index --index-info
  git write-tree
)

# Print the commit message for the PR, given its title, author and state.
message() {
  local trailers
  if [ "$kind" = mathlib4 ]; then
    # A bare #123 would point to a PR of the fork.
    printf '%s (mathlib4 PR %s)\n\n' \
      "$(printf %s "$1" | sed -E "s~(^|[^[:alnum:]_/])#([0-9]+)~\1$REPO#\2~g")" "$number"
  else
    printf '%s (#%s)\n\n' "$1" "$number"
  fi
  printf 'Imported from https://github.com/%s/pull/%s\n' "$REPO" "$number"
  printf '(opened by %s, %s, as of commit %s).\n' "$2" "$3" "$(git rev-parse --short=10 "$head")"
  trailers=$({ tail -n +2 <<<"$people"
    git log --no-merges --format='%(trailers:key=Co-authored-by,valueonly)' "$fork_point..$head"
  } | grep -vF -e '[bot]' -e "$(head -1 <<<"$people")" | awk 'NF && !seen[$0]++' || true)
  [ -z "$trailers" ] || printf '\n%s\n' "$(sed 's/^/Co-authored-by: /' <<<"$trailers")"
}

cmd_start() {
  local options="" kind number branch source_ref info title author state base_branch remote target
  while [[ ${1:-} = --* ]]; do
    case $1 in
      --any-file | --any-code) options="$options$1 " ;;
      *) die "unknown option $1" ;;
    esac
    shift
  done
  set_pr mathlib4g 0
  if [[ ${1:-} =~ ^#?([0-9]+)$ ]]; then
    set_pr mathlib4 "${BASH_REMATCH[1]}"
  elif [[ ${1:-} =~ ^https://github\.com/([^/]+/[^/]+)/pull/([0-9]+)([/?#].*)?$ ]]; then
    case ${BASH_REMATCH[1]} in
      "$MATHLIB") set_pr mathlib4 "${BASH_REMATCH[2]}" ;;
      "$FORK") set_pr mathlib4g "${BASH_REMATCH[2]}" ;;
      *) die "this is not a PR of $MATHLIB or $FORK" ;;
    esac
  else
    die "give the number of a mathlib4 PR, or the URL of a PR of mathlib4 or the fork"
  fi
  [ "$(git symbolic-ref -q --short HEAD)" = "$MAIN" ] || die "switch to $MAIN first"
  require_clean

  say "Looking up $kind PR $number"
  info=$(gh pr view "$number" --repo "$REPO" --json title,author,state,baseRefName \
    --jq '[.title, .author.login, (.state | ascii_downcase), .baseRefName] | map(gsub("[[:cntrl:]]"; " "))[]')
  { read -r title; read -r author; read -r state; read -r base_branch; } <<<"$info"
  echo "    $title"
  echo "    https://github.com/$REPO/pull/$number ($state, by $author)"
  case $kind/$state/$title in
    mathlib4/merged/* | mathlib4/*/"[Merged by Bors]"*)
      die "this PR is part of mathlib already; get it with g/sync-upstream.sh" ;;
    mathlib4g/merged/*) die "this PR is merged already" ;;
  esac
  if [ "$kind" = mathlib4 ]; then remote=upstream target=master; else remote=origin target=$MAIN; fi
  [ "$base_branch" = "$target" ] ||
    say "Note: this PR is meant for the branch $base_branch; changes from there come along"

  ! git show-ref -q --verify "refs/heads/$branch" ||
    die "the branch $branch exists already; to start over: git branch -D $branch"
  local earlier
  earlier=$(git log --format='%h %s' -E --grep="github\.com/$REPO/pull/$number\$" "$MAIN")
  [ -z "$earlier" ] || say "Note: $MAIN already has an import of this PR:
$earlier"

  git fetch -q "$remote" "$target"
  git fetch -q "$remote" "refs/pull/$number/head"
  local head fork_point people before after
  head=$(git rev-parse FETCH_HEAD)
  fork_point=$(git merge-base "$remote/$target" "$head") ||
    die "the PR has no history in common with $remote/$target"
  git merge-base --is-ancestor "$fork_point" HEAD ||
    say "Note: the PR builds on a newer $target than $MAIN has here. If it doesn't build, update $MAIN first."

  if [ "$kind" = mathlib4g ] && git rev-parse -q --verify "$UPSTREAM" >/dev/null; then
    # As one ordinary commit, these would lose their link to mathlib's history.
    git merge-base --is-ancestor "$(git merge-base "$UPSTREAM" "$head")" HEAD ||
      die "the PR brings in mathlib commits that $MAIN lacks; get those with g/sync-upstream.sh first"
  fi

  # Two commits in the fork's layout: mathlib where the PR branched off, and the PR on top of it.
  # Only their difference is applied, and neither ends up in the history. So git never takes mathlib
  # commits that the PR is based on for synced ones, and the PR's version of g/ is never checked out.
  before=$(git commit-tree "$(in_fork_layout "$fork_point")" -m "before the PR")
  after=$(in_fork_layout "$head")
  ! git diff --quiet "$before" "$after" || die "the PR changes nothing but the fork's own files, which may only
change by commits made on $MAIN"

  say "Changes in the PR:"
  git diff --stat=100 "$before" "$after"
  local ignored other risky code own=("${OWN_ANY_CASE[@]}")
  [ "$kind" = mathlib4 ] || own+=(":(top,icase)README.md")
  ignored=$(git diff --name-only --no-renames "$fork_point" "$head" -- "${own[@]}")
  [ -z "$ignored" ] || say "Ignoring the PR's changes to the fork's own files:
$ignored"
  other=$({ git diff --name-only --no-renames "$before" "$after" | grep -vE "$SOURCES"
    git diff --raw --no-renames "$before" "$after" | sed -nE $'s/^:[0-7]+ (120000|160000) .*\t(.*)/\\2 (link)/p'
  } || true)
  if [ -n "$other" ]; then
    say "NOT part of mathlib's sources or docs, so these may contain scripts or build settings:
$other"
    [[ $options = *--any-file* ]] || die "stopped before changing anything. Look at these files in the PR; to import it
anyway: $ME start $options--any-file ${1##*#}"
  fi
  code=$(g/find-code.py "$before" "$after") || {
    [ -n "$code" ] || die "g/find-code.py failed"
    say "The PR changes files with code that can run during the build or in an editor, or with
misleading characters:
$(head -60 <<<"$code")"
    [ "$(wc -l <<<"$code")" -le 60 ] || echo "... for all of it: g/find-code.py $before $after"
    [[ $options = *--any-code* ]] || die "stopped before changing anything. Read these lines in the PR; to import it
anyway: $ME start $options--any-code ${1##*#}"
  }
  risky=$(git diff -U0 --no-renames "$before" "$after" -- '*.lean' | awk '
    /^\+\+\+ / { file = substr($0, 7); next }
    !/^\+/ || /^\+ *(--|\* |- )/ { next }
    /^\+ *(@\[[^]]*\] *)?((private|protected|public|unsafe) +)*axiom / ||
    /(^|[^A-Za-z0-9_`.])(sorry|sorryAx|native_decide)([^A-Za-z0-9_`]|$)/ {
      print file ": " substr($0, 2) }' | cut -c1-150)
  if [ "$(wc -l <<<"$risky")" -gt 20 ]; then
    risky="$(head -20 <<<"$risky")
... and $(($(wc -l <<<"$risky") - 20)) more"
  fi
  [ -z "$risky" ] || say "Note: 'merge' and 'pr' will refuse this PR until these are replaced by proofs:
$risky"

  # Bots only fix the formatting.
  people=$(git log --no-merges --format='%an <%ae>' "$fork_point..$head" | grep -vF '[bot]' |
    sort | uniq -c | sort -rn | sed -E 's/^ *[0-9]+ //' || true)
  [ -n "$people" ] || die "cannot tell who wrote the PR"
  local main_author
  main_author=$(head -1 <<<"$people")
  after=$(message "$title" "$author" "$state" |
    GIT_AUTHOR_NAME=${main_author% <*} GIT_AUTHOR_EMAIL=$(sed -E 's/.*<(.*)>$/\1/' <<<"$main_author") \
      GIT_AUTHOR_DATE=$(git show -s --format=%aI "$head") git commit-tree "$after" -p "$before")
  git update-ref "$source_ref" "$after"

  git switch -q --no-track -c "$branch"
  say "Applying the changes on $branch"
  # Don't commit yet: git can merge references.bib wrongly without reporting a conflict.
  # Conflicts are listed below, once the files that need no decision are resolved.
  local output
  output=$(git cherry-pick --no-commit "$after" 2>&1) ||
    [ -n "$(git diff --name-only --diff-filter=U)" ] ||
    die "git could not apply the changes; to undo: git switch $MAIN && git branch -D $branch
$output"

  # Should never happen, but nothing from g/ may run otherwise.
  if ! git diff --cached --quiet HEAD -- "${OWN_ANY_CASE[@]}" ":(exclude)MATHLIB-README.md"; then
    git reset -q --merge
    die "the PR changed the fork's own files, so it was undone"
  fi

  local bib_ok=true
  g/merge-bib.py "$before" "$after" || bib_ok=false
  update_import_lists "$MAIN"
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
  git reset --merge && git switch $MAIN && git branch -D $branch
EOF
  exit 1
}

cmd_continue() {
  local branch kind number source_ref unmerged
  require_import_branch
  if [ -n "$(git rev-list -1 "$MAIN..HEAD")" ]; then
    require_clean
    require_no_markers
    say "The changes are committed already"
  else
    unmerged=$(git diff --name-only --diff-filter=U)
    [ -z "$unmerged" ] || die "still unresolved (fix, then 'git add'):
$unmerged"
    require_no_markers
    git diff --quiet || die "there are unstaged changes; 'git add' them first"
    update_import_lists "$MAIN"
    if git diff --cached --quiet; then
      git switch -q "$MAIN" && git branch -q -D "$branch"
      say "$MAIN already has everything from this PR; nothing to do"
      return
    fi
    git commit -q -C "$source_ref"
    say "Committed:"
    git show -s --format='    %s%n    Author: %an' HEAD
  fi

  cat <<EOF

Now look through the changes, build them in a sandbox, and commit any fixes to this branch:
  git show
  g/sandbox.sh lake build
Then put it on $MAIN, directly or through a PR in the fork (add --ci to run mathlib's checks first):
  $ME merge
  $ME pr
EOF
}

# Turn the commits after $1 into one, with the message and author of the import. If the message was
# edited on the branch, keep that, as long as it still links to the PR.
collapse() {
  local commits import
  commits=$(git rev-list "$1..HEAD")
  import=$(git rev-list -E --grep="github\.com/$REPO/pull/$number\$" "$1..HEAD" | tail -1)
  if [ "$import" != "$commits" ]; then
    [ -n "$import" ] || import=$source_ref
    git rev-parse -q --verify "$import^{commit}" >/dev/null ||
      die "no commit on this branch links to the PR; start over with '$ME start https://github.com/$REPO/pull/$number'"
    say "Collapsing the branch into one commit (before: $(git rev-parse HEAD))"
    git reset -q --soft "$1"
    git commit -q -C "$import"
  fi
}

run_ci() {
  if [ "${1:-}" = --ci ]; then
    say "Running mathlib's CI checks, and the check for axioms"
    g/sandbox.sh --check g/ci.sh || die "some checks failed, so $MAIN is unchanged and nothing was pushed. Commit fixes
and try again. Without --ci, only the check 'axioms' has to pass"
  else
    say "Building in a sandbox, and checking that no axioms were added"
    g/sandbox.sh --check g/ci.sh axioms || die "the check failed, so $MAIN is unchanged and nothing was pushed. Commit fixes
and try again"
  fi
}

require_ready() { # the commit to build on
  require_clean
  git merge-base --is-ancestor "$1" HEAD ||
    die "$1 has new commits; run 'git rebase $1', then try again"
  [ -n "$(git rev-list -1 "$1..HEAD")" ] || die "nothing is committed here; run '$ME continue'"
  require_no_markers
}

cmd_merge() {
  local branch kind number source_ref merged
  require_import_branch
  require_ready "$MAIN"
  require_own_files "$MAIN"
  run_ci "$@"
  collapse "$MAIN"
  git switch -q "$MAIN"
  git merge -q --ff-only "$branch"
  git branch -q -d "$branch"
  git update-ref -d "$source_ref"
  say "On $MAIN now, not pushed yet:"
  git show -s --format='%h %s%n%n%b' HEAD
  merged=$(git rev-parse HEAD)
  say "Adding it to the release notes"
  g/release.py notes --commit || say "That failed. Fix it, then run: g/release.py notes --commit"
  [ "$kind" = mathlib4 ] || cat <<EOF
GitHub can't tell that the PR is merged. After pushing, close it with:
  gh pr close $number --repo $REPO --comment "Merged as $merged."
EOF
}

cmd_pr() {
  local branch kind number source_ref url
  require_import_branch
  git fetch -q origin "$MAIN"
  require_ready "origin/$MAIN"
  require_own_files "origin/$MAIN"
  [ "$(git merge-base HEAD "$MAIN")" = "$(git rev-parse "origin/$MAIN")" ] ||
    die "this branch contains commits of $MAIN that are not on GitHub; push $MAIN first"
  run_ci "$@"
  collapse "origin/$MAIN"
  say "Pushing $branch"
  git push --force-with-lease -u origin "$branch"

  url=$(gh pr list --repo "$FORK" --head "$branch" --state open --json url --jq '.[].url')
  [ -n "$url" ] || url=$(gh pr create --repo "$FORK" --base "$MAIN" --head "$branch" \
    --title "$(git show -s --format=%s HEAD)" --body "$(git show -s --format=%b HEAD)")
  cat <<EOF

PR: $url
Merge it with "Rebase and merge", which keeps the commit's message and author:
  gh pr merge $url --rebase
Then update $MAIN and the release notes:
  g/release.py finish
EOF
  [ "$kind" = mathlib4 ] || echo "Then close the original PR: gh pr close $number --repo $REPO"
}

main() {
  case $* in
    "start "* | continue | merge | "merge --ci" | pr | "pr --ci")
      cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
      "cmd_$1" "${@:2}"
      ;;
    -h | --help | help) usage ;;
    *) usage >&2; exit 2 ;;
  esac
}

# Read the whole script before running it, since switching branches may change files under it.
main "$@"; exit
