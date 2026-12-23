# mathlib4g

Why did I fork mathlib4? I've tried to get gammoids into mathlib4, but I'm not able to comply with the rather non-human naming conventions in mathlib without the help of AI. Not only had I to endure Claude Opus butchering all names in my files from nice, sensible and human names into generic conventional names that comply with mathlib's standards - but then my PR got flagged for LLM use and was rejected. Therefore I'm going to be the maintainer and curator of the gammoids version of mathlib4, and I would like it to be **the version of mathlib where the community is more lenient with the usage of LLMs**. I think there should be a place where people can contribute even though they need to rely on modern technology in order to do so, and I hope this may be the place where that happens. So in the future the *g* in mathlib4*g* may be considered to not only stand for *gammoids*, but also for a more *generous* community approach. **Feel free to open a PR to this repo if you think your rejected PR from mathlib deserves a second, more lenient chance!** - although you might not need to, because I am also going to curate PRs into the fork myself.

So far, `mathlib4g` is a fork of [mathlib4](https://github.com/leanprover-community/mathlib4) that adds
transversal matroids, routings and linkings in digraphs, and gammoids:

| File | Contents |
|---|---|
| `Mathlib/Combinatorics/Matroid/Transversal.lean` | Partial transversals and transversal matroids |
| `Mathlib/Combinatorics/Digraph/Routing.lean` | Routings, linkings and the Linkage Lemma of Ingleton and Piff |
| `Mathlib/Combinatorics/Matroid/Gammoid.lean` | Strict gammoids and gammoids |

Everything else is unchanged mathlib. The fork's default branch is `main`; it follows mathlib's
`master`. The package is still called `mathlib`, and all module names stay the same.

This file only describes the fork. For mathlib itself, see [MATHLIB-README.md](MATHLIB-README.md).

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
[`g/merge-bib.py`](g/merge-bib.py) for `docs/references.bib`. If there are no conflicts left, it also
renames the READMEs back, and you can go on with step 3.

The folder `g/` and the files `FORK-README.md` and `MATHLIB-README.md` belong to the fork. If
mathlib ever has anything under these names, in any upper and lower case, `start` lists it and
ignores it: it is replaced by the fork's version before the merge, so it never gets into the working
folder. The same goes for mathlib deleting files there. This only works through the script, so
**don't run `git merge upstream/master` or `git pull upstream` by hand**.

### 2. Resolve conflicts, if there are any

* **`Mathlib.lean`**: accept either version, then regenerate it with `lake exe mk_all`.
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

Get the prebuilt mathlib files and build:

```bash
PATH="/usr/bin:$PATH" lake exe cache get
lake build
```

`PATH="/usr/bin:$PATH"` makes the cache tool use macOS's own `curl`. The `curl` that Anaconda
puts first on the `PATH` is too old, and with it almost all downloads fail. If the download fails,
**don't** run `lake build`: it would then compile all of mathlib from source, which takes hours.

`cache get` also works in this fork, because it reads mathlib's own cache first. Files are matched
by their content and imports, so all of upstream mathlib downloads. Only the fork's own files and
`Mathlib.lean` compile locally, in seconds. If many files are missing, mathlib's CI may not have
built that `master` commit yet: wait a while and run `cache get` again.

If the build fails, see [below](#when-the-build-fails-after-a-merge). Commit the fixes to the sync
branch, in as many commits as you like.

### 4. Run mathlib's CI checks (optional)

```bash
g/ci.sh
```

This runs the checks that mathlib's CI would run on a PR, see [below](#running-mathlibs-ci-checks).
Commit any fixes to the sync branch. You can skip this step and run the checks as part of the next
one instead.

### 5. Open the PR

```bash
g/sync-upstream.sh pr        # without the CI checks
g/sync-upstream.sh pr --ci   # run all CI checks first, and stop if one fails
```

This collapses the branch into a single merge commit, pushes it and opens a PR into `main`. To
change something afterwards, commit it to the branch and run the same command again: it updates the
PR.

### 6. Merge the PR

**Use "Create a merge commit", never "Squash and merge" or "Rebase and merge".** The script prints
the commands:

```bash
gh pr merge <PR URL> --merge
git switch main && git pull
git branch -d <branch> && git push origin --delete <branch>
```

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

GitHub Actions are turned off for the fork, so [`g/ci.sh`](g/ci.sh) runs mathlib's checks locally, on
any branch:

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

Check that the main results still have no `sorry` and use only the standard axioms
`propext`, `Classical.choice` and `Quot.sound`:

```lean
import Mathlib.Combinatorics.Matroid.Gammoid

#print axioms Matroid.gammoid_indep_iff
#print axioms Digraph.linkable_iff_isTransversal
#print axioms Matroid.IsBase.isTransversal
```

Run it with `lake env lean <file>`.

### Adding the gammoid files

Until they are merged, the fork's files live on the `gammoids` branch of the old clone in
`~/git/mathlib4`. To bring them in:

```bash
git fetch ~/git/mathlib4 gammoids
git merge FETCH_HEAD
lake exe mk_all
```

Then build as above and push.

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
* `rev` can also be a commit hash or a tag, to pin a version.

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
