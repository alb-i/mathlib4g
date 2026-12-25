#!/usr/bin/env python3
"""Keep g/RELEASE-NOTES.md up to date, and turn the current state into a version.

  g/release.py notes            add everything that is new on main to the section "Unreleased"
  g/release.py notes --commit   the same, and commit it; `g/import-pr.sh merge` does this by itself
  g/release.py finish           after a PR of g/sync-upstream.sh or g/import-pr.sh was merged on
                                GitHub: update main, add it to the notes, and delete the branch
  g/release.py version          call the current state the next version (v1.01, v1.02, ...): commit
                                the notes on main and tag that commit

The entries come from the commits on main: PRs imported with g/import-pr.sh, other PRs, syncs with
mathlib4, and other commits that change the library's Lean files. PRs and commits that only change
the setup of the project, such as scripts or READMEs, are left out. Entries that are there already
are never changed, so edit them as you like. Nothing is ever pushed.
"""

import datetime
import os
import re
import subprocess
import sys
from pathlib import Path

MATHLIB = "leanprover-community/mathlib4"
UPSTREAM = "upstream/master"
MAIN = "main"
NOTES = "g/RELEASE-NOTES.md"
OWN = [":(top,icase)g", ":(top,icase)README.md", ":(top,icase)FORK-README.md"]
IMPORTED, OTHER_PRS, OTHER, SYNCS = SECTIONS = [
    "PRs from mathlib4", "Other PRs", "Other Lean changes", "Syncs with mathlib4"]
LIBRARIES = [f":(glob){library}{files}"
             for library in ("Mathlib", "MathlibTest", "Archive", "Counterexamples", "Wanted")
             for files in (".lean", "/**/*.lean")]
MARKER = re.compile(r"<!-- Complete up to commit ([0-9a-f]+)\..*?-->", re.S)


def die(message):
    sys.exit(f"error: {message}")


def git(*args, check=True):
    p = subprocess.run(["git", *args], capture_output=True, text=True, encoding="utf-8")
    if check and p.returncode:
        die(f"git {args[0]} failed: {p.stderr.strip()}")
    return p.stdout.strip() if check else p.returncode == 0


def is_ancestor(a, b):
    return git("merge-base", "--is-ancestor", a, b, check=False)


def show(commit, form):
    return git("show", "-s", f"--format={form}", commit)


def escape(text):
    """Commit messages are plain text, but the notes are Markdown. Keep `code` as it is."""
    parts = re.split(r"(`[^`]+`)", " ".join(text.split()))
    return "".join(x if i % 2 else re.sub(r"([\\`*_\[\]<>])", r"\\\1", x)
                   for i, x in enumerate(parts))


def entry(commit, fork):
    """The section and the line for an ordinary commit."""
    subject, body = show(commit, "%s"), show(commit, "%b")
    author = escape(show(commit, "%an"))
    m = re.search(r"^Imported from https://github\.com/([\w.-]+/[\w.-]+)/pull/(\d+)$", body, re.M)
    if m:
        repo, number = m.groups()
        name = "mathlib4 PR " if repo == MATHLIB else "PR #"
        subject = re.sub(rf" \((mathlib4 PR |#){number}\)( \(#\d+\))?$", "", subject)
        return (IMPORTED if repo == MATHLIB else OTHER_PRS,
                f"{escape(subject)} ([{name}{number}](https://github.com/{repo}/pull/{number}), "
                f"by {author})")
    if not git("diff-tree", "-r", "--root", "--no-commit-id", "--name-only", commit,
               "--", *LIBRARIES):
        return None  # only the setup of the project
    m = re.search(r" \(#(\d+)\)$", subject)
    if m:
        return OTHER_PRS, pr_line(subject[:m.start()], m[1], author, fork)
    link = f"https://github.com/{fork}/commit/{commit}"
    return OTHER, f"{escape(subject)} ([{commit[:10]}]({link}))"


def pr_line(title, number, author, fork):
    return f"{escape(title)} ([PR #{number}](https://github.com/{fork}/pull/{number}), by {author})"


def new_entries(since, fork):
    """What the commits on main after `since` did, oldest first."""
    found = []
    revs = [f"{since}..HEAD"] if since else ["HEAD", "--not", UPSTREAM]
    for c in git("rev-list", "--first-parent", "--reverse", *revs).split():
        parents = show(c, "%P").split()
        if not parents or git("diff", "--name-only", parents[0], c) == NOTES:
            continue
        entries, pr = [], None
        if len(parents) == 1:
            entries.append(entry(c, fork))
            if entries[0] and entries[0][0] == OTHER_PRS or re.search(r" \(#\d+\)$", show(c, "%s")):
                pr = c
        else:
            old, new = (git("merge-base", x, UPSTREAM) for x in (parents[0], c))
            commits = git("rev-list", "--no-merges", "--reverse", f"{parents[0]}..{c}",
                          "--not", UPSTREAM).split()
            own = [entry(x, fork) for x in commits]
            m = re.match(r"Merge pull request #(\d+) from ", show(c, "%s"))
            if m:
                pr = c
                imports = [e for x, e in zip(commits, own) if "Imported from " in show(x, "%b")]
                if imports:
                    own = imports
                elif any(own):
                    title = show(c, "%b").split("\n")[0] or show(c, "%s")
                    own = [(OTHER_PRS, pr_line(title, m[1], escape(show(commits[0], "%an")), fork))]
            entries += own
            if old != new:
                n = git("rev-list", "--count", f"{old}..{new}")
                link = f"https://github.com/{MATHLIB}/compare/{old[:10]}...{new[:10]}"
                entries.append((SYNCS, f"`master` as of {show(new, '%cs')}, `{new[:10]}` "
                                       f"([{n} commits]({link}))"))
        if pr and git("diff", "--name-only", parents[0], c, "--", *OWN):
            print(f"warning: the PR merged in {c[:10]} changed the fork's own files (g/ or "
                  f"README.md):\n  git diff {parents[0][:10]} {c[:10]} -- g README.md",
                  file=sys.stderr)
        found += filter(None, entries)
    return found


def add(section, entries):
    """Add entries to the text of the section "Unreleased"."""
    parts = re.split(r"^### (.+)\n", section, flags=re.M)
    head = parts[0].rstrip()
    groups = {name: text.strip() for name, text in zip(parts[1::2], parts[2::2])}
    for name, line in entries:
        groups[name] = (groups.get(name, "") + f"\n* {line}").strip()
    order = SECTIONS + [name for name in groups if name not in SECTIONS]
    return head + "\n\n" + "".join(
        f"### {name}\n\n{groups[name]}\n\n" for name in order if groups.get(name))


def update():
    text = Path(NOTES).read_text(encoding="utf-8")
    m = re.search(r"^## Unreleased\n(.*?)(?=^## |\Z)", text, re.M | re.S)
    if not m:
        die(f'{NOTES} has no section "## Unreleased"')
    mark = MARKER.search(m[1])
    since = mark and mark[1]
    if since and not is_ancestor(since, "HEAD"):
        die(f"{NOTES} is complete up to {since}, but that is not on {MAIN}")
    fork = re.sub(r"^.*github\.com[:/]|\.git$", "", git("remote", "get-url", "origin"))
    entries = new_entries(since, fork)
    section = MARKER.sub("", m[1])
    marker = f"<!-- Complete up to commit {git('rev-parse', '--short=10', 'HEAD')}. " \
             "g/release.py adds what came after it. -->"
    section = f"\n{marker}\n\n{add(section, entries).strip()}".rstrip() + "\n\n"
    new = (text[:m.start(1)] + section + text[m.end(1):]).rstrip() + "\n"
    # Don't touch the file just to move the marker past commits without entries.
    if entries or not since:
        Path(NOTES).write_text(new, encoding="utf-8")
    for name, line in entries:
        print(f"  {name}: {line}")
    print(f"{len(entries)} new entries in {NOTES}")


def commit_notes():
    if git("diff", "--name-only", "HEAD", "--", NOTES):
        git("commit", "-q", "-m", "Update the release notes", "--", NOTES)
        print(f"Committed them on {MAIN}, not pushed yet")


def finish():
    branch = git("branch", "--show-current")
    git("fetch", "-q", "origin", MAIN)
    remote = f"origin/{MAIN}"
    if not is_ancestor(MAIN, remote) and not is_ancestor(remote, MAIN):
        die(f"{MAIN} and {remote} have both changed; run: git switch {MAIN} && git pull")
    if branch != MAIN:
        m = re.fullmatch(r"sync/mathlib4-.+|import/(mathlib4g?)-pr-(\d+)", branch)
        if not m:
            die(f"on '{branch}', which is not a branch of g/sync-upstream.sh or g/import-pr.sh")
        merged = is_ancestor("HEAD", remote)
        if not merged and m[1]:
            # "Rebase and merge" makes a new commit, but with the same message.
            merged = git("log", "--format=%h", "-E", f"--grep=/{m[1]}/pull/{m[2]}$",
                         f"HEAD..{remote}")
            pushed = f"refs/remotes/origin/{branch}"
            if merged and git("rev-parse", "-q", "--verify", pushed, check=False) and \
                    git("rev-parse", pushed) != git("rev-parse", "HEAD"):
                die(f"{branch} has commits that were not in the PR")
        if not merged:
            die(f"{branch} is not in {remote} yet: merge the PR first. If a sync was squashed by "
                "accident, see the README")
        git("switch", "-q", MAIN)
    if not is_ancestor(remote, MAIN):
        git("merge", "-q", "--ff-only", remote)
    update()
    commit_notes()
    if git("rev-parse", MAIN) != git("rev-parse", remote):
        print(f"To publish that:\n  git push origin {MAIN}")
    if branch != MAIN:
        git("branch", "-q", "-D", branch)
        if m[1]:
            git("update-ref", "-d", f"refs/{m[1]}-pr/{m[2]}")
        print(f"Deleted {branch} here. To delete it on GitHub too:\n"
              f"  git push origin --delete {branch}")


def version():
    git("fetch", "-q", "origin", MAIN)
    if not is_ancestor(f"origin/{MAIN}", "HEAD"):
        die(f"origin/{MAIN} has commits that {MAIN} lacks; pull first")
    update()
    text = Path(NOTES).read_text(encoding="utf-8")
    m = re.search(r"^## Unreleased\n\n(<!--.*?-->)\n(.*?)(?=^## |\Z)", text, re.M | re.S)
    if not m or not re.search(r"^\* ", m[2], re.M):
        die(f'there is nothing under "Unreleased" in {NOTES}')
    known = git("tag", "--list", "v1.*") + "\n" + git("ls-remote", "--tags", "origin", "v1.*") + \
        "\n" + "\n".join(re.findall(r"^## (v1\.\d+)", text, re.M))
    name = f"v1.{max([0, *map(int, re.findall(r'(?m)v1[.]([0-9]+)$', known))]) + 1:02d}"
    base = git("merge-base", "HEAD", UPSTREAM)
    lean = Path("lean-toolchain").read_text().strip().split(":")[-1]
    head = f"## {name} ({datetime.date.today()})\n\nBased on mathlib4 `master` as of " \
           f"{show(base, '%cs')}, [`{base[:10]}`](https://github.com/{MATHLIB}/commit/{base}), " \
           f"with Lean `{lean}`.\n"
    text = text[:m.start()] + f"## Unreleased\n\n{m[1]}\n\n" + head + m[2] + text[m.end():]
    Path(NOTES).write_text(text, encoding="utf-8")
    git("commit", "-q", "-m", f"Release {name}", "--", NOTES)
    git("tag", "-a", name, "-m", f"mathlib4g {name}")
    print(f"\nCommitted the notes and tagged them as {name}. To publish both:\n"
          f"  git push --atomic origin {MAIN} {name}\n"
          f"To undo this before pushing:\n  git tag -d {name} && git reset --soft HEAD^")


def main():
    command = " ".join(sys.argv[1:])
    if command not in ("notes", "notes --commit", "finish", "version"):
        print(__doc__.strip())
        sys.exit(0 if sys.argv[1:] in (["help"], ["-h"], ["--help"]) else 2)
    root = Path(__file__).resolve().parent.parent
    os.chdir(root)
    if command != "finish" and git("branch", "--show-current") != MAIN:
        die(f"switch to {MAIN} first: the release notes only change there")
    if not git("rev-parse", "-q", "--verify", UPSTREAM, check=False):
        die(f"{UPSTREAM} is missing; run: git fetch upstream master")
    dirty = git("diff", "--name-only", "HEAD").splitlines()
    if command == "finish" and dirty or command == "version" and any(f != NOTES for f in dirty):
        die("there are uncommitted changes; commit or stash them first")
    if command == "finish":
        finish()
    elif command == "version":
        version()
    else:
        update()
        if command == "notes --commit":
            commit_notes()


if __name__ == "__main__":
    main()
