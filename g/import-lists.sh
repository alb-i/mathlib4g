# shellcheck shell=bash
# Used by g/import-pr.sh and g/sync-upstream.sh, not meant to be run.
#
# Regenerate the files that import a whole folder, such as Mathlib.lean, from the list of files.
# This does what `lake exe mk_all` does, but runs no code from the checkout.
#
#   update_import_lists COMMIT   COMMIT has the version of these files to start from. A file is left
#                                alone if this method doesn't reproduce that version.

import_list() { # commit, folder, command that lists the files
  "${@:3}" -- "$2/" | grep '\.lean$' | sed 's#/#.#g; s/\.lean$//' | LC_ALL=C sort -u |
    awk -v prefix="${2//\//.}." '
      # First the old version: print the lines above the list, and remember the others, since some
      # say "meta import".
      NR == FNR { if (index($NF, prefix) == 1) line[$NF] = $0; else print; next }
      { print ($1 in line) ? line[$1] : "public import " $1 }' <(git show "$1:$2.lean") -
}

update_import_lists() {
  local dir
  for dir in Mathlib/Tactic Mathlib Archive Counterexamples; do
    if import_list "$1" "$dir" git ls-tree -r --name-only "$1" |
      cmp -s - <(git show "$1:$dir.lean"); then
      import_list "$1" "$dir" git ls-files >"$dir.lean"
      git add -- "$dir.lean"
    else
      say "Note: check $dir.lean with 'g/sandbox.sh g/ci.sh imports'"
    fi
  done
}
