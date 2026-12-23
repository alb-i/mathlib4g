#!/usr/bin/env bash
#
# Run a command, such as a build, on a throwaway copy of this checkout, where it can do no harm.
# Building a Lean file can run any code in it, so use this for code that you don't trust yet.
#
#   g/sandbox.sh lake build
#   g/sandbox.sh g/ci.sh axioms
#
#   g/sandbox.sh --check g/ci.sh axioms
#
# With --check, the compiled proofs are checked afterwards, outside the reach of the command: that
# nothing uses `sorry` or a nonstandard axiom, and that Lean's kernel accepts everything that was
# changed since main. This also notices if code in the build switched off or changed Lean's checks.
#
# The command, and all programs it starts, can write only to the copy, which is deleted afterwards.
# They can't use the network, read other files in /Users or /Volumes, see your environment
# variables, or control other programs. Results are shown, but not kept: only the logs of g/ci.sh
# are copied back to .lake/g-ci.
#
# This needs macOS. The copy takes no extra disk space, since APFS shares the unchanged files.

set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

# Run a command in the sandbox. It can write only to $1, and read only $box and $2.
boxed() {
  local write=$1 read=$2
  shift 2
  # The pipe keeps the command away from the terminal, and `tr` keeps it from sending it commands.
  /usr/bin/env -i PATH="$elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin" \
    HOME="$box/work/home" TMPDIR="$box/work/tmp" ELAN_HOME="$elan" LANG="${LANG:-en_US.UTF-8}" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 G_SANDBOX=1 LEAN_PATH="${LEAN_PATH:-}" \
    /usr/bin/sandbox-exec -D WRITE="$write" -D READ="$read" -D BOX="$box" -D ELAN="$elan" \
    -f "$box/profile" "$@" </dev/null 2>&1 | tr -d '\033'
}

main() {
  local check=false
  if [ "${1:-}" = --check ]; then check=true; shift; fi
  case ${1:-} in
    "" | -h | --help | help) sed -n '3,21s/^# \{0,1\}//p' "$0"; exit ;;
  esac
  [ -x /usr/bin/sandbox-exec ] || die "this needs macOS's sandbox-exec"
  local root box elan rc=0 log
  root=$(cd "$(dirname "$0")/.." && pwd -P)
  cd "$root"

  # There is no network in the sandbox, so get mathlib's cache first. That runs only mathlib's own
  # cache tool, unless the tool or the build settings were changed.
  if git diff --quiet main -- Cache lakefile.lean lakefile.toml lake-manifest.json lean-toolchain; then
    mkdir -p .lake/g-ci
    g/ci.sh fetch >.lake/g-ci/sandbox.log 2>&1 </dev/null ||
      { tail -20 .lake/g-ci/sandbox.log >&2; die "could not get mathlib's cache"; }
  else
    echo "Build settings differ from main, so mathlib's cache is not updated outside the sandbox."
  fi

  box=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/mathlib4g-sandbox.XXXXXX")" && pwd -P)
  # shellcheck disable=SC2064
  trap "rm -rf '$box'" EXIT
  trap 'exit 130' INT TERM
  mkdir -p "$box/work/home" "$box/work/tmp"
  # Clone the folder in one step; `cp -c` takes much longer, since it goes file by file.
  /usr/bin/python3 -I - "$root" "$box/work/repo" <<'PY' || cp -Rc "$root" "$box/work/repo"
import ctypes, sys
libc = ctypes.CDLL(None, use_errno=True)
sys.exit(libc.clonefile(sys.argv[1].encode(), sys.argv[2].encode(), 0) != 0)
PY

  cat >"$box/profile" <<'SB'
(version 1)
(allow default)
(deny network*)
; Other programs, such as Finder or Terminal, are not in the sandbox, so don't let it ask them.
(deny mach-lookup)
(deny mach-register)
(deny appleevent-send)
(deny lsopen)
(deny job-creation)
(deny signal (target others))
(deny file-write*)
(allow file-write* (subpath (param "WRITE")) (literal "/dev/null"))
; File names stay visible, since finding a file needs all folders above it.
(deny file-read-data (subpath "/Users") (subpath "/Volumes") (literal "/dev/tty"))
(allow file-read-data (subpath (param "BOX")) (subpath (param "READ")) (subpath (param "ELAN")))
SB
  elan=$(cd "${ELAN_HOME:-$HOME/.elan}" && pwd -P)
  (cd "$box/work/repo" && LEAN_PATH="" boxed "$box/work" "$box" "$@") || rc=$?
  # Programs that are still running can't write to the folder under its new name.
  mv "$box/work" "$box/done"

  # Not if it is a link: that could lead to a file that the sandbox couldn't read.
  for log in "$box"/done/repo/.lake/g-ci/*.log; do
    if [ -f "$log" ] && [ ! -L "$log" ] && [ ! -L "$box/done/repo/.lake/g-ci" ] &&
      [ ! -L "$box/done/repo/.lake" ]; then
      cp -P "$log" .lake/g-ci/
    fi
  done
  if $check && [ $rc = 0 ]; then
    echo "Checking the compiled proofs again, independently of the build"
    git diff --name-only --no-renames --diff-filter=d main -- '*.lean' |
      sed -nE 's#/#.#g; s/^((Mathlib|Archive|Counterexamples|Wanted)(\..*)?)\.lean$/\1/p' >"$box/changed"
    LEAN_PATH=$(printf '%s:' "$root"/.lake/packages/*/.lake/build/lib/lean)$root/.lake/build/lib/lean
    # This time, nothing can be written, except to an empty folder.
    mkdir -p "$box/work/home" "$box/work/tmp"
    boxed "$box/work" "$root" lean --run g/check-axioms.lean \
      --untrusted "$box/done/repo/.lake/build/lib/lean" "$box/changed" \
      Mathlib Archive Counterexamples Wanted || rc=$?
  fi
  return $rc
}

main "$@"; exit
