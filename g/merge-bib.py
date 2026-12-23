#!/usr/bin/env python3
"""Merge docs/references.bib entry by entry, while a git merge is in progress.

With two commits as arguments, `g/merge-bib.py BASE THEIRS`, it does the same for changes between
these commits that were applied with `git cherry-pick --no-commit`; g/import-pr.sh uses this.

git merges the file line by line. Two new entries next to each other are then a conflict, and
sometimes git reports no conflict but leaves duplicate or misplaced entries. This script compares
whole entries by key instead. It keeps new entries from both sides, in the file's sort order, and
takes changes and removals made on only one side. If nothing is left to decide, it runs `git add`
on the file and exits with 0.

An entry that both sides changed in incompatible ways is left between conflict markers, and the
script exits with 1: edit those entries, then run `git add docs/references.bib`.

If the file was edited since git merged it, the script leaves it alone.
"""

import re
import subprocess
import sys
import tempfile
from pathlib import Path

BIB = "docs/references.bib"
OPEN = "<<<<<<< ours (whole entry)"


def die(msg):
    sys.exit(f"error: {msg}")


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, capture_output=True, encoding="utf-8")


def parse(text, side):
    """Split a bib file into its header and a dictionary from keys to entries."""
    header, *chunks = re.split(r"(?m)^(?=@)", text)
    entries = {}
    for chunk in chunks:
        m = re.match(r"@\w+\{\s*([^,\s]+)\s*,", chunk)
        if not m:
            die(f"cannot read this entry ({side}): {chunk.splitlines()[0]}")
        if m[1] in entries:
            die(f"the key {m[1]} occurs twice ({side})")
        entries[m[1]] = chunk.rstrip()
    return header, entries


def same(a, b):
    """Whether two entries agree up to whitespace. `None` stands for a missing entry."""
    if a is None or b is None:
        return a is b
    return a.split() == b.split()


def show(rev):
    result = git("show", f"{rev}:{BIB}")
    if result.returncode:
        die(result.stderr.strip())
    return result.stdout


def unlabel(text):
    """Drop the labels of conflict markers, which depend on how the merge was started."""
    return re.sub(r"(?m)^([<>|]{7}) .*$", r"\1", text)


def merge(base, ours, theirs):
    """Three-way merge of one entry. Returns the result and whether it is a conflict."""
    if same(ours, theirs) or same(ours, base):
        return theirs, False
    if same(theirs, base):
        return ours, False
    if None not in (base, ours, theirs):
        # Both sides changed the entry, but perhaps in different places.
        with tempfile.TemporaryDirectory() as tmp:
            paths = [Path(tmp, name) for name in ("ours", "base", "theirs")]
            for path, text in zip(paths, (ours, base, theirs)):
                path.write_text(text.rstrip("\n") + "\n", encoding="utf-8")
            result = git("merge-file", "-p", *map(str, paths))
        if result.returncode == 0:
            return result.stdout.rstrip("\n"), False
    parts = [OPEN, ours, "=======", theirs, ">>>>>>> theirs"]
    return "\n".join(p.rstrip("\n") for p in parts if p is not None), True


def field(entry, name):
    """The value of a field, reduced to lowercase letters and digits."""
    m = re.search(rf"(?ims)^\s*{name}\s*=\s*(.*?),?\s*(?=^\s*\w+\s*=|^\}}|\Z)", entry)
    return re.sub(r"[\W_]", "", m[1]).lower() if m else ""


def main():
    if len(sys.argv) == 3:
        ancestor, other = sys.argv[1:]
        options = [f"--merge-base={ancestor}"]
    elif len(sys.argv) > 1:
        print(__doc__.strip())
        sys.exit(0 if sys.argv[1] in ("-h", "--help") else 2)
    else:
        other, options = "MERGE_HEAD", []
        if git("rev-parse", "-q", "--verify", other).returncode:
            die("no merge in progress")
        ancestor = git("merge-base", "HEAD", other).stdout.split()[0]
    texts = [show(rev) for rev in (ancestor, "HEAD", other)]
    if texts[0] in texts[1:] or texts[1] == texts[2]:
        print(f"{BIB} was changed on one side only; nothing to do.")
        return

    # Redo git's own merge (without touching any files) to see whether the file was edited since.
    result = git("merge-tree", "--write-tree", *options, "HEAD", other)
    tree = result.stdout.split("\n")[0]
    path = ROOT / BIB
    if not path.exists() or unlabel(path.read_text(encoding="utf-8")) != unlabel(show(tree)):
        die(f"{BIB} was edited since git merged it; leaving it alone.\n"
            f"If it is resolved, run: git add {BIB}")

    (base_head, base), (our_head, ours), (their_head, theirs) = (
        parse(text, side) for text, side in zip(texts, ("ancestor", "ours", "theirs"))
    )

    header, clash = merge(base_head, our_head, their_head)
    if header and not header.endswith("\n"):
        header += "\n"
    conflicts = ["(the comment at the top)"] if clash else []

    # Keep the order of `theirs`, and put our entries where bibtool would sort them.
    order = list(theirs)
    for key in ours:
        if key not in theirs:
            pos = (i for i, k in enumerate(order) if k.lower() > key.lower())
            order.insert(next(pos, len(order)), key)

    merged = []
    for key in order:
        entry, clash = merge(base.get(key), ours.get(key), theirs.get(key))
        if clash:
            conflicts.append(key)
        if entry is not None:
            merged.append(entry)
    path.write_text(header + "\n\n".join(merged) + "\n", encoding="utf-8")

    def report(what, keys):
        if keys:
            print(f"  {what}: {', '.join(keys)}")

    print(f"Merged {BIB} ({len(merged)} entries):")
    gone = [k for k in base if (k in ours) != (k in theirs) and k not in conflicts]
    if options:
        # `ours` is usually much newer than BASE, so only the changes in `theirs` are of interest.
        gone = [k for k in gone if k in ours]
    else:
        report("only in ours", [k for k in ours if k not in theirs and k not in base])
    report("new in theirs", [k for k in theirs if k not in ours and k not in base])
    report("removed", gone)

    # The same work under two keys: either one side renamed the key, or both sides added it.
    renamed = []
    for key in (k for k in ours if k not in theirs):
        for other in (k for k in theirs if k not in ours):
            match = [n for n in ("doi", "title")
                     if field(ours[key], n) and field(ours[key], n) == field(theirs[other], n)]
            if not match or (key in base and other in base):
                continue
            if key in base:
                renamed.append(f"{key} -> {other}")
            elif other in base:
                renamed.append(f"{other} -> {key}")
            else:
                print(f"  warning: {key} (ours) and {other} (theirs) have the same {match[0]}")
    report("probably renamed", renamed)

    if conflicts:
        report("CHANGED ON BOTH SIDES", conflicts)
        print(f"Edit these between the conflict markers, then run: git add {BIB}")
        sys.exit(1)
    added = git("add", "--", BIB)
    if added.returncode:
        die(added.stderr.strip())
    print("No conflicts left; the file is staged.")


ROOT = Path(__file__).resolve().parent.parent
if __name__ == "__main__":
    main()
