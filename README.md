# mathlib4g

Why did I fork mathlib4? I've tried to get gammoids into mathlib4, but I'm not able to comply with the rather non-human naming conventions in mathlib without the help of AI. Not only had I to endure Claude Opus butchering all names in my files from nice, sensible and human names into generic conventional names that comply with mathlib's standards - but then my PR got flagged for LLM use and was rejected. Therefore I'm going to be the maintainer and curator of the gammoids version of mathlib4, and I would like it to be **the version of mathlib where the community is more lenient with the usage of LLMs**. I think there should be a place where people can contribute even though they need to rely on modern technology in order to do so, and I hope this may be the place where that happens. So in the future the *g* in mathlib4*g* may be considered to not only stand for *gammoids*, but also for a more *generous* community approach. **Feel free to open a PR to this repo if you think your rejected PR from mathlib deserves a second, more lenient chance!**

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

On `main`, with no uncommitted changes:

```bash
git fetch upstream
git merge upstream/master
```

If the merge reports conflicts:

* **`Mathlib.lean`**: accept either version, then regenerate it with `lake exe mk_all`.
* **`docs/references.bib`**: keep both sides' entries.
* **The fork's own files**: fix them as for any other conflict.

Then get the prebuilt mathlib files and build:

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

When the build succeeds, push:

```bash
git push
```

### When the build fails after a merge

The fork's files are not tested by mathlib's CI, so mathlib changes can break them. Common causes:

* **Renamed or deprecated lemmas**: deprecation warnings name the replacement.
* **New linters**: the warning says what to change. CI-like strict checking is
  `lake build --wfail Mathlib.Combinatorics.Matroid.Gammoid`.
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
