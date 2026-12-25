# mathlib4g

`mathlib4g` is a fork of [mathlib4](https://github.com/leanprover-community/mathlib4) that started
out adding transversal matroids, routings and linkings in digraphs, and gammoids; and now also
contains other curated changes while closely tracking mathlib4.

This file only describes the fork. For mathlib itself, see [MATHLIB-README.md](MATHLIB-README.md).

* **[Release notes](g/RELEASE-NOTES.md)**: what was added to the fork, and when
* **[Contributing](g/CONTRIBUTE.md)**: how to contribute, also with the help of LLMs

## Justification of the fork

Why did I fork mathlib4? I've tried to get gammoids into mathlib4, but I'm not able to comply with the rather non-human naming conventions in mathlib without the help of AI. Not only had I to endure Claude Opus butchering all names in my files from nice, sensible and human names into generic conventional names that comply with mathlib's standards - but then my PR got flagged for LLM use and was rejected. Therefore I'm going to be the maintainer and curator of the gammoids version of mathlib4, and I would like it to be **the version of mathlib where the community is more lenient with the usage of LLMs**. I think there should be a place where people can contribute even though they need to rely on modern technology in order to do so, and I hope this may be the place where that happens. So in the future the *g* in mathlib4*g* may be considered to not only stand for *gammoids*, but also for a more *generous* community approach. **Feel free to open a PR to this repo if you think your rejected PR from mathlib deserves a second, more lenient chance!** - although you might not need to, because I am also going to curate PRs into the fork myself.

## Remotes

| Remote | Repository | Used for |
|---|---|---|
| `origin` | `alb-i/mathlib4g` | Pushing the fork |
| `upstream` | `leanprover-community/mathlib4` | Pulling new mathlib changes |

To set up a new clone:

```bash
git clone https://github.com/alb-i/mathlib4g.git
cd mathlib4g
git remote add upstream https://github.com/leanprover-community/mathlib4.git
```

GitHub Actions are turned off for this repository, since mathlib's CI workflows need mathlib's
own infrastructure.

## Pulling changes from mathlib4

New mathlib changes are merged on a separate branch, which then goes into `main` through a PR. The
script [`g/sync-upstream.sh`](g/sync-upstream.sh) does the git work. It needs the `upstream` remote
(see above) and the [GitHub CLI](https://cli.github.com) `gh`, logged in.

### 1. Start the sync

On `main`, with no uncommitted changes and nothing left to push or pull:

```bash
g/sync-upstream.sh start
```

This creates the branch `sync/mathlib4-<date>` and commits the READMEs under their upstream names
(`README.md` → `FORK-README.md`, `MATHLIB-README.md` → `README.md`), so that git applies mathlib's
README changes to mathlib's README. Then it merges `upstream/master`, using
[`g/merge-bib.py`](g/merge-bib.py) for `docs/references.bib`, and regenerates `Mathlib.lean` and the
like. If there are no conflicts left, it also renames the READMEs back, and you can go on with step
3.

The folder `g/` and the files `FORK-README.md` and `MATHLIB-README.md` belong to the fork. If
mathlib ever has anything under these names, in any upper and lower case, `start` lists it and
ignores it: it is replaced by the fork's version before the merge, so it never gets into the working
folder. The same goes for mathlib deleting files there. This only works through the script, so
**don't run `git merge upstream/master` or `git pull upstream` by hand**.

### 2. Resolve conflicts, if there are any

* **`Mathlib.lean`** and other import lists: nothing to do. `start` and `continue` regenerate them
  from the list of files.
* **`docs/references.bib`**: `start` has already merged this file, keeping both sides' entries. Only
  entries that both sides changed in incompatible ways are left between conflict markers: decide
  those by hand.
* **The fork's own files**: fix them as for any other conflict.

`git add` the resolved files, then finish the merge and rename the READMEs back:

```bash
g/sync-upstream.sh continue
```

`g/merge-bib.py` also prints two things to look at:

* **"have the same doi" or "have the same title"**: mathlib has added a work that the fork already
  cites under another key. Remove the fork's entry and use mathlib's key in the fork's files.
* **"probably renamed"**: mathlib has changed a key. If the fork's files cite the old one, update
  them.

It works in any other merge too, for example when a contributor's branch conflicts in
`docs/references.bib`: run `g/merge-bib.py` before committing the merge.

While the conflicts are open, the READMEs still have their upstream names: git can't commit the
renaming before the merge is finished.

To give up instead, run `git merge --abort`, `git switch main` and `git branch -D <branch>`.

### 3. Build

Build in a sandbox, since a sync brings in new code that runs during the build:

```bash
g/sandbox.sh lake build
```

[`g/sandbox.sh`](g/sandbox.sh) runs any command on a throwaway copy of the checkout. The command can
write only to that copy, and it can't use the network or read your other files. It needs macOS. The
build results are not kept.

Before that, it gets mathlib's prebuilt files. If the sync changed the Lean version, the build
settings or the cache tool, this download runs in the sandbox as well. For that step, the sandbox
allows HTTPS connections to the internet, and code in it could read the copy of this checkout, but
no other files of yours. The downloads are kept in `~/.cache/mathlib4g-sandbox` for the next run,
apart from those of the normal cache tool. If the sync needs a new version of Lean, that is
installed with `elan` first, but only if it is an official release.

Mathlib's cache also works in this fork, because the tool reads mathlib's own cache first. Files are
matched by their content and imports, so all of upstream mathlib downloads. Only the fork's own
files and `Mathlib.lean` compile locally, in seconds. If many files are missing, mathlib's CI may
not have built that `master` commit yet: wait a while and try again.

Opening files in an editor that runs Lean is not sandboxed.

If the build fails, see [below](#when-the-build-fails-after-a-merge). Commit the fixes to the sync
branch, in as many commits as you like.

### 4. Run mathlib's CI checks (optional)

```bash
g/sandbox.sh g/ci.sh
```

This runs the checks that mathlib's CI would run on a PR, see [below](#running-mathlibs-ci-checks).
Commit any fixes to the sync branch. You can skip this step and run the checks as part of the next
one instead.

### 5. Open the PR

```bash
g/sync-upstream.sh pr        # without the CI checks
g/sync-upstream.sh pr --ci   # run all CI checks in the sandbox first, and stop if one fails
```

This collapses the branch into a single merge commit, pushes it and opens a PR into `main`. To
change something afterwards, commit it to the branch and run the same command again: it updates the
PR. If the branch changes the fork's own files, the script stops, see
[below](#the-forks-own-files).

### 6. Merge the PR

**Use "Create a merge commit", never "Squash and merge" or "Rebase and merge".** The script prints
the command. Then update `main`:

```bash
gh pr merge <PR URL> --merge
g/release.py finish
```

`finish` checks that the PR is merged, updates your local `main`, adds the sync to the
[release notes](#release-notes-and-versions), commits those, and deletes the branch. Push `main`
afterwards: the next sync only starts when `main` is the same on GitHub.

From then on, the new mathlib is part of `main`, and normal builds run it without the sandbox.
Outside the sandbox, get mathlib's prebuilt files before you build:

```bash
PATH="/usr/bin:$PATH" lake exe cache get
lake build
```

`PATH="/usr/bin:$PATH"` makes the cache tool use macOS's own `curl`. The `curl` that Anaconda
puts first on the `PATH` is too old, and with it almost all downloads fail. If the download fails,
**don't** run `lake build`: it would then compile all of mathlib from source, which takes hours.

### Why merge, and why not squash?

The fork has changes that will never go into mathlib, so its history and mathlib's stay apart for
good. Merging fits that: each conflict is resolved once, and `main` is never rewritten, so
projects that pin a commit keep working. Rebasing the fork's commits onto `upstream/master` would
rewrite `main` at every sync.

Git only knows which mathlib changes are already in the fork because the merge commit has the
mathlib commit as its second parent. A squash merge drops that parent, and the next sync would run
into the old conflicts again. That is why the script collapses the branch itself, into one commit
that keeps both parents. PRs that don't bring in mathlib changes can be squashed as usual.

If a sync PR was squashed by accident, record the missing parent on `main`. The mathlib commit is
the one named in the PR's title:

```bash
git switch main && git pull
git merge -s ours <mathlib commit>
git push
```

### Running mathlib's CI checks

GitHub Actions are turned off for the fork, so [`g/ci.sh`](g/ci.sh) runs mathlib's checks locally,
on any branch:

```bash
g/ci.sh              # everything
g/ci.sh quick        # a few seconds: only checks that don't need a built mathlib
g/ci.sh build lint   # only the named checks
```

| Check | What it checks |
|---|---|
| `files` | Whitespace, line endings, file names, ignored and executable files |
| `style` | `lake exe lint-style` |
| `imports` | `Mathlib.lean` and the like are up to date (`lake exe mk_all --check`) |
| `bib` | `docs/references.bib` is normalized; needs `brew install bib-tool` |
| `build` | Mathlib builds without warnings or other output |
| `libs` | The same for `Archive`, `Counterexamples` and `Wanted` |
| `axioms` | Nothing uses `sorry` or a nonstandard axiom, see [below](#keeping-the-fork-free-of-axioms) |
| `test` | `lake test` |
| `lint` | `lake lint` |
| `db` | The declarations named in `docs/*.yaml` exist; needs Python's `yaml` module |
| `scripts` | Mathlib's helper scripts and dependencies still build |

`quick` covers the first four. A check whose tool is not installed is reported as skipped, not as
failed. The checks change no tracked files, and the full output is in `.lake/g-ci/<check>.log`.

The script fetches mathlib's cache by itself. If more than 100 files are missing from it, the checks
that need them fail, so that it never compiles all of mathlib. Set `CI_MAX_MISSING` to change the
limit.

Some parts of mathlib's CI are left out because they only make sense for mathlib's own repository:
uploading and testing the cache, checking PR titles and labels, `lake-manifest.json` and the GitHub
workflows, and posting reports.

### When the build fails after a merge

The fork's files are not tested by mathlib's CI, so mathlib changes can break them. Common causes:

* **Renamed or deprecated lemmas**: deprecation warnings name the replacement.
* **New linters**: the warning says what to change. To check strictly, like mathlib's CI, run
  `g/ci.sh build lint`.
* **Changed conventions**: for example, mathlib switched docstrings to Verso in December 2026,
  so citations are now written `{cite "key"}[text]` and emphasis is `_text_`.

### Keeping the fork free of axioms

Everything in the fork should use only the axioms that mathlib uses: `propext`, `Classical.choice`
and `Quot.sound`. To check that:

```bash
g/ci.sh axioms
```

This builds `Mathlib`, `Archive`, `Counterexamples` and `Wanted`. Then
[`g/check-axioms.lean`](g/check-axioms.lean) goes through the compiled files and follows what every
declaration depends on, private ones included. So it also finds axioms that are only used
indirectly, `sorry`, and `native_decide`, which makes Lean trust compiled code instead of a proof.

`g/import-pr.sh` always runs this check before a PR's changes get to `main`. For a sync, use
`g/sync-upstream.sh pr --ci`, which includes it.

The check can't tell whether a definition means what its name says: for that, someone has to read
it. On its own, it also doesn't notice code that tampers with Lean during the build, for example by
turning off the proof checker. For code you don't trust, use `g/sandbox.sh --check g/ci.sh axioms`,
as `g/import-pr.sh` does. `MathlibTest` isn't checked, since mathlib's own tests use `sorry` and
axioms.

### Adding the gammoid files

Until they are merged, the fork's files live on the `gammoids` branch of the old clone in
`~/git/mathlib4`. To bring them in:

```bash
git fetch ~/git/mathlib4 gammoids
git merge FETCH_HEAD
lake exe mk_all
```

Then build as above and push.

## The fork's own files

The folder `g/` and this `README.md` only change by commits made directly on `main`, never through a
PR, because the scripts in `g/` run on your computer. The scripts take care of that:

* `g/sync-upstream.sh` and `g/import-pr.sh` ignore what mathlib or a PR has under these names.
* Their `pr` and `merge` commands stop if you changed these files on the branch.
* `g/release.py` warns about PRs that were merged on GitHub and changed them.

**So don't merge other people's PRs with the button on GitHub**, which has no such protection. Use
`g/import-pr.sh`, see below. Only the PRs that the scripts opened are fine to merge there.

## Bringing in a PR

[`g/import-pr.sh`](g/import-pr.sh) puts the changes of a PR on top of `main`: of a mathlib4 PR, for
example one that mathlib rejected, or of one that somebody opened in the fork. The result is a
single commit that has the PR's author as its author and links to the PR. Like the sync script, it
needs the `upstream` remote and `gh`.

### 1. Start the import

On `main`, with no uncommitted changes, give the number of a mathlib4 PR, or the URL of any PR of
mathlib4 or the fork:

```bash
g/import-pr.sh start 12345
g/import-pr.sh start https://github.com/alb-i/mathlib4g/pull/5
```

This lists what the PR changes, applies it on a new branch like `import/mathlib4-pr-12345`, and
commits it. `docs/references.bib` is merged entry by entry, and `Mathlib.lean` and the like are
regenerated.

Only the PR's own changes are applied, not the mathlib commits it is based on. **Don't merge a PR's
branch by hand**: that would bring in those commits too, along with anything the PR has in `g/`.

If other files have conflicts, which is common for older PRs, resolve them, `git add` them and run:

```bash
g/import-pr.sh continue
```

### 2. Read the changes before you build

Building a Lean file can run any code in it, and so can opening it in an editor: macros and tactics
are programs that can also read or delete your files. `start` runs nothing from the PR, and helps
you to check first:

* It ignores the PR's version of [the fork's own files](#the-forks-own-files). If a mathlib4 PR
  changes mathlib's README, that goes to `MATHLIB-README.md`.
* It stops if the PR changes anything outside mathlib's sources and docs, such as scripts,
  `lakefile.lean` or GitHub workflows. If you want those changes, use `start --any-file 12345`.
* It stops if a file that the PR changes has code that can run during the build, such as `#eval`,
  macros, tactics or `initialize`, or misleading characters, such as invisible ones or a Cyrillic `a`.
  It lists the lines, also those that were in the file before. If they are fine, use
  `start --any-code 12345`. Most PRs that only add mathematics have no such code.
* It lists lines with `sorry`, `axiom` or `native_decide`, which step 4 doesn't accept.

The search for code ([`g/find-code.py`](g/find-code.py)) only reads the text. It is meant to rather
report too much than too little, but it can't prove that a file is harmless. So look at `git show`
yourself, and don't open the files in an editor that runs Lean before you have.

### 3. Build and fix

Build in a sandbox:

```bash
g/sandbox.sh lake build
```

This works as [for a sync](#3-build), but a PR never gets network access. The results are not kept,
so the next build compiles the PR's files again.

Older PRs often need fixes for the current mathlib, see
[above](#when-the-build-fails-after-a-merge). Commit them to the branch, in as many commits as you
like. Fixing proofs is easiest in an editor, but that runs the PR's code outside the sandbox, so
read the PR first.

### 4. Put it on `main`

Either directly, and then `git push` yourself:

```bash
g/import-pr.sh merge
```

Or through a PR in the fork, which the script opens. Merge that one with "Rebase and merge", which
keeps the commit as it is:

```bash
g/import-pr.sh pr
g/release.py finish   # after the PR is merged
```

`merge` and `finish` also add the PR to the [release notes](#release-notes-and-versions), in a
separate commit.

`merge` and `pr` first build the library in the sandbox and [check that no axioms were
added](#keeping-the-fork-free-of-axioms). Then Lean's kernel checks all new and affected proofs
again, independently of the build, in case the PR's code changed Lean's own checks. If something
fails, they stop, and `main` stays as it is. With `--ci` at the end, all of [mathlib's CI
checks](#running-mathlibs-ci-checks) have to pass too. Then they collapse the branch into one
commit.

The commit message looks like this. To change it, use `git commit --amend` on the branch, but keep
the link:

```
feat(Combinatorics): some theorem (mathlib4 PR 12345)

Imported from https://github.com/leanprover-community/mathlib4/pull/12345
(opened by someone, closed, as of commit 0123456789).
```

From then on, the PR's code is part of the fork, and normal builds run it without the sandbox.

Once the commit is on GitHub, the original PR may show publicly that it was mentioned here. GitHub
doesn't notice that a PR of the fork was merged this way, so the script prints the command to close
it.

## Release notes and versions

[`g/RELEASE-NOTES.md`](g/RELEASE-NOTES.md) lists the imported mathlib4 PRs, other PRs, other changes
to the Lean code and the syncs with mathlib4. PRs and commits that only change the setup of the
project, such as scripts or READMEs, are left out.

You don't have to edit this file. `g/import-pr.sh merge` and `g/release.py finish` add everything
that is new on `main` and commit it. The entries come from the commit messages, and link to the PRs.
They are never changed afterwards, so you can still reword them. To add what came to `main` in
another way:

```bash
g/release.py notes            # add it, so that you can look at it first
g/release.py notes --commit   # add and commit it
```

To call the current state of `main` a version:

```bash
g/release.py version
```

This adds what is still missing, moves everything under "Unreleased" to the next version (`v1.01`,
`v1.02` and so on), commits the notes, and tags that commit. It pushes nothing, but prints the
command for that. It runs no checks either, so run `g/ci.sh` first.

## Using mathlib4g in a Lean project

In the project's `lakefile.toml`, require the fork in place of mathlib:

```toml
[[require]]
name = "mathlib"
git = "https://github.com/alb-i/mathlib4g"
rev = "main"
```

* `name` must stay `mathlib`: it has to match `package mathlib` in the fork's `lakefile.lean`.
* Leave out `scope = "leanprover-community"`, which points to the official mathlib package.
* `rev` can also be a [version](g/RELEASE-NOTES.md) such as `v1.01`, or a commit hash, to pin it.

For a `lakefile.lean`:

```lean
require mathlib from git "https://github.com/alb-i/mathlib4g" @ "main"
```

Then fetch the fork and its cache:

```bash
PATH="/usr/bin:$PATH" lake update mathlib
lake build
```

`lake-manifest.json` records the exact commit. Running `lake update mathlib` again moves the
project to the newest commit of `main`, so commit `lake-manifest.json` to keep builds
reproducible.

Imports are the same as with mathlib:

```lean
import Mathlib.Combinatorics.Matroid.Gammoid

open Matroid

example {V : Type*} [Finite V] (D : Digraph V) (T E X : Set V) :
    (D.gammoid T E).Indep X ↔ D.Routable X T ∧ X ⊆ E :=
  gammoid_indep_iff
```

### Lean version (elan)

elan installs and runs the Lean version named in the project's `lean-toolchain` file. That file
must match the fork's `lean-toolchain`, which is the version upstream mathlib used at the last
merge. `lake update` usually updates it. If it doesn't, copy it:

```bash
cp .lake/packages/mathlib/lean-toolchain lean-toolchain
```

If the versions differ, the update skips the cache download and says so. Run
`PATH="/usr/bin:$PATH" lake exe cache get` yourself after fixing `lean-toolchain`.

### Other packages that require mathlib

If another dependency of the project also requires mathlib, the project's own requirement wins, so
that package is built against this fork. This only works if the package supports the fork's
mathlib version.

## License

Like mathlib, this fork is released under the Apache 2.0 license; see [LICENSE](LICENSE).
