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
# They can't use the network, read other files in /Users or /Volumes (macOS) or /home (Linux), see
# your environment variables, or control other programs. Results are shown, but not kept: only the
# logs of g/ci.sh are copied back to .lake/g-ci.
#
# On a branch of g/sync-upstream.sh, the build settings and the tool that downloads mathlib's cache
# may be new. So the download runs in the sandbox too, before the command: with HTTPS access to the
# internet, but with the same limits otherwise. Downloads are kept in ~/.cache/mathlib4g-sandbox.
#
# Supports macOS (sandbox-exec + APFS clonefile) and Linux (bubblewrap + pasta + btrfs reflinks).

set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

# On Linux, delegate to the separately owned bubblewrap/pasta wrapper if present.
if [ "$(uname -s)" = Linux ]; then
  sandbox_bin="${MATHLIB4G_SANDBOX_BIN:-/opt/mathlib4g/bin/mathlib4g-sandbox}"
  if [ -x "$sandbox_bin" ]; then
    exec "$sandbox_bin" "$@"
  fi
  die "Linux sandbox helper not found at $sandbox_bin (run mathlib4g-sandbox-linux/setup.sh)"
fi

# Run a command in the sandbox, `offline` or `online` ($1). It can write only to $2, and read only
# $box and $3.
boxed() {
  local net=$1 write=$2 read=$3
  shift 3
  # The pipe keeps the command away from the terminal, and `tr` keeps it from sending it commands.
  /usr/bin/env -i PATH="$elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin" \
    HOME="$box/work/home" TMPDIR="$box/work/tmp" ELAN_HOME="$elan" LANG="${LANG:-en_US.UTF-8}" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 G_SANDBOX="$net" LEAN_PATH="${LEAN_PATH:-}" \
    PYTHONPATH="$box/python" CI_MAX_MISSING="${CI_MAX_MISSING:-100}" \
    /usr/bin/sandbox-exec -D WRITE="$write" -D READ="$read" -D BOX="$box" -D ELAN="$elan" \
    -f "$box/$net" "$@" </dev/null 2>&1 | tr -d '\033'
}

# Clone a folder in one step; `cp -c` takes much longer, since it goes file by file.
clone() {
  /usr/bin/python3 -I - "$1" "$2" <<'PY' || cp -Rc "$1" "$2"
import ctypes, sys
libc = ctypes.CDLL(None, use_errno=True)
sys.exit(libc.clonefile(sys.argv[1].encode(), sys.argv[2].encode(), 0) != 0)
PY
}

# Delete the copy, also after Ctrl+C.
cleanup() {
  local i
  trap '' INT TERM HUP # Pressing Ctrl+C again must not stop this halfway.
  for ((i = 0; i < 10; i++)); do
    # Programs that are still running could write new files while the old ones are deleted.
    # This only stops programs that were started from here.
    pkill -KILL -g 0 -f "$box/" || true
    rm -rf "$box" 2>/dev/null && return
    sleep 1
  done
  echo "warning: could not delete $box" >&2
}

# Delete the copies of earlier runs that had no chance to do it, for example after a crash.
cleanup_old() {
  local old pid
  for old in "${TMPDIR:-/tmp}"/mathlib4g-sandbox.*; do
    pid=$(cat "$old/pid" 2>/dev/null) || continue
    [ -L "$old" ] || kill -0 "$pid" 2>/dev/null || rm -rf "$old" || true
  done
}

main() {
  local check=false
  if [ "${1:-}" = --check ]; then check=true; shift; fi
  case ${1:-} in
    "" | -h | --help | help) sed -n '3,25s/^# \{0,1\}//p' "$0"; exit ;;
  esac
  [ -x /usr/bin/sandbox-exec ] || die "this needs macOS's sandbox-exec (or Linux mathlib4g-sandbox)"
  local root elan rc=0 log online=false toolchain yaml from
  local kept=${XDG_CACHE_HOME:-$HOME/.cache}/mathlib4g-sandbox
  root=$(cd "$(dirname "$0")/.." && pwd -P)
  cd "$root"

  mkdir -p .lake/g-ci
  elan=$(cd "${ELAN_HOME:-$HOME/.elan}" && pwd -P)

  # The command can't use the network, so get mathlib's cache first. If the build settings and the
  # cache tool are the same as on main, this runs no new code, so it doesn't need a sandbox.
  if git diff --quiet main -- Cache lakefile.lean lakefile.toml lake-manifest.json lean-toolchain; then
    g/ci.sh fetch >.lake/g-ci/sandbox.log 2>&1 </dev/null ||
      { tail -20 .lake/g-ci/sandbox.log >&2; die "could not get mathlib's cache"; }
  elif [[ $(git symbolic-ref -q --short HEAD) = sync/mathlib4-* ]]; then
    online=true
    # The sandbox can't install Lean. Do that here, but only if it is an official version.
    toolchain=$(cat lean-toolchain)
    [[ $toolchain =~ ^leanprover/lean4:v[0-9]+\.[0-9]+\.[0-9]+(-rc[0-9]+)?$ ]] ||
      die "lean-toolchain doesn't name an official Lean release: $toolchain"
    if [ ! -d "$elan/toolchains/$(sed 's#/#--#; s#:#---#' <<<"$toolchain")" ]; then
      echo "Installing $toolchain"
      (cd / && "$elan/bin/elan" toolchain install "$toolchain") || die "could not install Lean"
    fi
  else
    echo "Build settings differ from main, so mathlib's cache is not updated outside the sandbox."
  fi

  cleanup_old
  box=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/mathlib4g-sandbox.XXXXXX")" && pwd -P)
  trap cleanup EXIT
  trap 'exit 130' INT TERM HUP
  echo $$ >"$box/pid"
  mkdir -p "$box/work/home" "$box/work/tmp"
  clone "$root" "$box/work/repo"

  # For the check `db`: the sandbox can't read Python packages in your home folder.
  mkdir "$box/python"
  if yaml=$(cd / && python3 -c 'import os, yaml; print(os.path.dirname(yaml.__file__))' 2>/dev/null); then
    mkdir "$box/python/yaml"
    cp "$yaml"/*.py "$box/python/yaml/"
  fi

  cat >"$box/offline" <<'SB'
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
(deny file-read-data (subpath "/Users") (subpath "/Volumes") (literal "/dev/tty")
  (subpath "/private/tmp") (subpath "/private/var/folders"))
(allow file-read-data (subpath (param "BOX")) (subpath (param "READ")) (subpath (param "ELAN")))
SB
  if $online; then
    { cat "$box/offline"; cat <<'SB'; } >"$box/online"
; HTTPS and looking up host names, but no connections to this computer.
(allow network-outbound (remote tcp "*:443") (literal "/private/var/run/mDNSResponder"))
(deny network-outbound (remote ip "localhost:*"))
SB
    echo "Getting mathlib's cache in the sandbox, since the build settings differ from main"
    # Start with what was downloaded before, by the sandbox or by the normal cache tool.
    mkdir -p "$box/work/home/.cache"
    from=${kept%/*}/mathlib
    [ ! "$kept" -nt "$from" ] || from=$kept
    [ ! -d "$from" ] || clone "$from" "$box/work/home/.cache/mathlib"
    (cd "$box/work/repo" && LEAN_PATH="" boxed online "$box/work" "$box" g/ci.sh fetch) \
      >.lake/g-ci/sandbox.log || rc=$?
    # Only the sandbox uses these files again: they come from a tool that isn't trusted yet.
    if [ -d "$box/work/home/.cache/mathlib" ] && [ ! -L "$box/work/home/.cache/mathlib" ]; then
      rm -rf "$kept"
      clone "$box/work/home/.cache/mathlib" "$kept"
    fi
    [ $rc = 0 ] || { tail -30 .lake/g-ci/sandbox.log >&2; die "could not get mathlib's cache"; }
  fi

  (cd "$box/work/repo" && LEAN_PATH="" boxed offline "$box/work" "$box" "$@") || rc=$?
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
    boxed offline "$box/work" "$root" lean --run g/check-axioms.lean \
      --untrusted "$box/done/repo/.lake/build/lib/lean" "$box/changed" \
      Mathlib Archive Counterexamples Wanted || rc=$?
  fi
  return $rc
}

main "$@"; exit
