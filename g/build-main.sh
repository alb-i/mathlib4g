#!/usr/bin/env bash
#
# Fetch mathlib's cache and build the fork's libraries on `main`, so that subsequent
# `g/sandbox.sh` runs clone a warm `.lake/build` instead of recompiling merged PRs.
#
# Only runs on `main`, since code on other branches may not be trusted yet and should be
# built in `g/sandbox.sh`. Stops if more than CI_MAX_MISSING files (default: 100) are missing
# from mathlib's cache, to avoid compiling all of mathlib from source.
#
# Usage:
#   g/build-main.sh [TARGET...]   (default: Mathlib Archive Counterexamples Wanted)

set -euo pipefail

MAIN=main
DEFAULT_TARGETS=(Mathlib Archive Counterexamples Wanted)

die() { echo "error: $*" >&2; exit 1; }
say() { echo "==> $*"; }
usage() { sed -n '3,11s/^# \{0,1\}//p' "$0"; }

fetch() {
  local out missing max=${CI_MAX_MISSING:-100}
  out=$(mktemp)
  # macOS's own curl: an older one earlier on the PATH makes most downloads fail.
  PATH="/usr/bin:$PATH" lake exe cache get "$@" 2>&1 | tee "$out" || { rm -f "$out"; return 1; }
  missing=$(sed -nE 's/.*[^0-9]([0-9]+) file\(s\) were not found.*/\1/p' "$out" | tail -1)
  rm -f "$out"
  if [ "${missing:-0}" -gt "$max" ]; then
    die "$missing files are missing from the cache (limit: $max).
Mathlib's CI may not have built this commit yet: try again later, or set CI_MAX_MISSING."
  fi
}

main() {
  case ${1:-} in
    -h | --help | help) usage; exit 0 ;;
  esac

  cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"

  local branch
  branch=$(git symbolic-ref -q --short HEAD) || die "not on a branch"
  [ "$branch" = "$MAIN" ] ||
    die "on '$branch', not on '$MAIN'; build untrusted branches with g/sandbox.sh instead"

  local targets=("$@")
  [ ${#targets[@]} -gt 0 ] || targets=("${DEFAULT_TARGETS[@]}")

  say "Fetching mathlib cache"
  fetch
  fetch Archive Counterexamples Wanted

  say "Building ${targets[*]}"
  lake build "${targets[@]}"
}

main "$@"; exit
