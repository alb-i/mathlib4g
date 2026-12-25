#!/usr/bin/env bash
#
# Run mathlib's CI checks locally, since GitHub Actions are turned off for the fork.
#
#   g/ci.sh              run all checks
#   g/ci.sh quick        run only the checks that don't need a built mathlib
#   g/ci.sh NAME...      run only the named checks
#
# Quick checks:
#   files      whitespace, line endings, file names, ignored and executable files
#   style      lake exe lint-style
#   imports    lake exe mk_all --check: Mathlib.lean and the like are up to date
#   bib        docs/references.bib is normalized (needs bibtool: brew install bib-tool)
# Checks that need a built mathlib:
#   build      Mathlib builds without warnings or other output
#   libs       the same for Archive, Counterexamples and Wanted
#   axioms     nothing uses sorry or an axiom that mathlib doesn't (not one of mathlib's checks)
#   test       lake test (MathlibTest)
#   lint       lake lint
#   db         declarations named in docs/*.yaml exist (needs Python's yaml module)
#   scripts    mathlib's helper scripts and dependencies still build
#
# All checks run even if an earlier one fails. No tracked file is changed. The full output is in
# .lake/g-ci/NAME.log. The checks follow .github/workflows/build_template.yml and
# lint_and_suggest_pr.yml; when those change, this script may need to change as well.
#
# If more than CI_MAX_MISSING files (default: 100) are missing from mathlib's cache, the checks that
# need them fail, instead of compiling mathlib for hours.

set -uo pipefail

QUICK="files style imports bib"
ALL="$QUICK build libs axioms test lint db scripts"
SKIPPED=77 # exit code of a check that can't run on this computer

usage() { sed -n '3,28s/^# \{0,1\}//p' "$0"; }

# Get cached files. Fails if so many are missing that building would take very long.
fetch() {
  [ "${G_SANDBOX:-}" != offline ] || return 0 # g/sandbox.sh did this already
  local out missing max=${CI_MAX_MISSING:-100}
  out=$(mktemp)
  # macOS's own curl: an older one earlier on the PATH makes most downloads fail.
  PATH="/usr/bin:$PATH" lake exe cache get "$@" 2>&1 | tee "$out" || { rm -f "$out"; return 1; }
  missing=$(sed -nE 's/.*[^0-9]([0-9]+) file\(s\) were not found.*/\1/p' "$out" | tail -1)
  rm -f "$out"
  if [ "${missing:-0}" -gt "$max" ]; then
    echo "error: $missing files are missing from the cache (limit: $max)."
    echo "Mathlib's CI may not have built this commit yet: try again later, or set CI_MAX_MISSING."
    return 1
  fi
}

# Build targets without warnings, then check that no module printed anything at all.
build_silently() {
  LEAN_ABORT_ON_PANIC=1 lake build --wfail "$@"
  lake build --no-build -q --iofail "$@"
}

# For g/sandbox.sh: get everything that the checks need.
check_fetch() {
  fetch
  fetch Archive Counterexamples Wanted
  fetch 'MathlibTest.+'
}

check_files() {
  python3 - <<'PY'
import os, subprocess, sys

def git(*args):
    out = subprocess.run(["git", "ls-files", "-z", *args], capture_output=True, check=True).stdout
    return [f for f in out.decode().split("\0") if f]

errors = []
files = [f for f in git() if os.path.isfile(f) and not os.path.islink(f)]
for f in files:
    with open(f, "rb") as h:
        data = h.read()
    if f.endswith(".lean") and os.access(f, os.X_OK):
        errors.append(f"{f}: Lean file with the executable bit set")
    if f.startswith("Mathlib/") and not f.endswith((".lean", ".md")):
        errors.append(f"{f}: files in Mathlib/ must be .lean or .md")
    if not data or b"\0" in data:
        continue
    if b"\r" in data:
        errors.append(f"{f}: carriage return")
    for n, line in enumerate(data.split(b"\n"), 1):
        if line != line.rstrip():
            errors.append(f"{f}:{n}: trailing whitespace")
    if not data.endswith(b"\n") or data.endswith(b"\n\n") or data == b"\n":
        errors.append(f"{f}: must end with exactly one newline")

seen = {}
for f in files:
    if seen.setdefault(f.lower(), f) != f:
        errors.append(f"{f}: differs from {seen[f.lower()]} only in upper and lower case")
# Only the repository's .gitignore files count, not the user's own.
for f in git("--cached", "--ignored", "--exclude-per-directory=.gitignore"):
    errors.append(f"{f}: committed, but ignored by .gitignore")

print("\n".join(errors) or f"{len(files)} files are fine")
sys.exit(bool(errors))
PY
}

check_style() { lake exe lint-style; }

check_imports() {
  lake exe mk_all --check || { echo "To fix: lake exe mk_all"; return 1; }
}

check_bib() {
  if ! command -v bibtool >/dev/null; then
    echo "bibtool is not installed (brew install bib-tool)"
    return $SKIPPED
  fi
  # lint-bib.sh rewrites the file, so give it a copy.
  local tmp rc=0
  tmp=$(mktemp -d)
  mkdir "$tmp/docs"
  cp docs/references.bib "$tmp/docs/"
  (cd "$tmp" && "$ROOT/scripts/lint-bib.sh") || rc=$?
  rm -rf "$tmp"
  [ $rc -eq 0 ] || echo "To fix: scripts/lint-bib.sh && rm docs/references.bib.old"
  return $rc
}

check_build() {
  fetch
  build_silently Mathlib
}

check_libs() {
  fetch
  fetch Archive Counterexamples Wanted
  build_silently Archive Counterexamples Wanted
}

check_axioms() {
  check_imports # A file that nothing imports would be missed below.
  fetch
  fetch Archive Counterexamples Wanted
  # `sorry` is only a warning here, so that all uses are listed below.
  lake build Mathlib Archive Counterexamples Wanted
  lake env lean --run g/check-axioms.lean Mathlib Archive Counterexamples Wanted
}

check_test() {
  fetch
  fetch 'MathlibTest.+'
  LEAN_ABORT_ON_PANIC=1 lake --iofail test
}

check_lint() {
  fetch
  LEAN_ABORT_ON_PANIC=1 lake lint -- --trace
}

check_db() {
  if ! python3 -c 'import yaml' 2>/dev/null; then
    echo "$(command -v python3) has no yaml module (python3 -m pip install pyyaml)"
    return $SKIPPED
  fi
  fetch
  # yaml_check.py leaves its results in the current directory, for check-yaml to read.
  trap 'rm -f 100.json 1000.json overview.json undergrad.json' EXIT
  python3 scripts/yaml_check.py docs/100.yaml docs/1000.yaml docs/overview.yaml docs/undergrad.yaml
  lake exe check-yaml
}

check_scripts() {
  fetch
  # This script compares with origin/master, but the fork's branch is called main.
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  sed 's#origin/master#origin/main#g' scripts/create_deprecated_modules.lean \
    >"$tmp/create_deprecated_modules.lean"
  lake env lean "$tmp/create_deprecated_modules.lean"
  lake env lean scripts/autolabel.lean
  lake exe check-title-labels --labels "t-algebra" "feat: dummy PR for testing"
  lake build Batteries Qq Aesop ProofWidgets Plausible
}

main() {
  local checks=$* c log rc start time failed="" skipped=""
  case ${1:-} in
    -h | --help | help) usage; exit ;;
    "") checks=$ALL ;;
    quick) checks=$QUICK; shift; [ $# -eq 0 ] || { usage >&2; exit 2; } ;;
  esac
  for c in $checks; do
    case " $ALL fetch " in
      *" $c "*) ;;
      *) echo "error: unknown check '$c' (known: quick $ALL)" >&2; exit 2 ;;
    esac
  done

  ROOT=$(cd "$(dirname "$0")/.." && pwd)
  cd "$ROOT" || exit 1
  mkdir -p .lake/g-ci
  trap 'echo; echo "interrupted"; exit 130' INT

  echo "Full output: .lake/g-ci/NAME.log"
  # One after the other: parallel lake runs in one checkout get in each other's way.
  for c in $checks; do
    log=.lake/g-ci/$c.log
    printf '%-9s' "$c"
    start=$SECONDS
    # Not in an `if` or `||`, which would turn off `set -e` inside the check.
    (set -e; "check_$c") >"$log" 2>&1 </dev/null
    rc=$?
    time=$((SECONDS - start))
    time=$(printf '%d:%02d' $((time / 60)) $((time % 60)))
    case $rc in
      0) echo "ok       $time" ;;
      "$SKIPPED") echo "SKIPPED  $(tail -1 "$log")"; skipped="$skipped $c" ;;
      *)
        echo "FAILED   $time"
        tail -25 "$log" | sed 's/^/    /'
        failed="$failed $c"
        ;;
    esac
  done

  [ -z "$skipped" ] || echo "Skipped:$skipped"
  if [ -n "$failed" ]; then
    echo "Failed:$failed"
    exit 1
  fi
  echo "No check failed."
}

main "$@"; exit
