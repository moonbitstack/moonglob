<h1 align="center">moonglob</h1>

<p align="center"><b>Zero-IO path algebra, sandbox traversal guards, globs, and <code>.gitignore</code> rules for MoonBit.</b></p>

---

```moonbit
// Normalize paths, join cleanly, and sandbox untrusted inputs without touching a filesystem.
assert_eq(@moonglob.normalize_path("/a/b/../c/"), "/a/c/")
assert_eq(@moonglob.jail_resolve("/srv/repo", "src/./lib/../main.mbt"), "/srv/repo/src/main.mbt")

// Linear-time wildcard, globstar, character-class, and brace matching.
let set = @moonglob.GlobSet::compile(["src/**/*.mbt", "tests/*.mbt"])
assert_true(set.matches("src/core/lib.mbt"))

// Git .gitignore precedence: negation, directory-only rules, and ancestor pruning.
let ign = @moonglob.IgnoreMatcher::parse("build/\n!build/keep.txt\n*.tmp\n")
assert_true(ign.is_ignored("build/keep.txt"))
assert_true(ign.is_ignored("a/b/scratch.tmp"))
```

## Packages

| Package | Responsibility | Spec |
|:--|:--|:--|
| `path` | POSIX & Windows `FsPath`, lexical normalization, relative diffs, `jail_resolve` traversal/device guards | [POSIX.1-2017](https://pubs.opengroup.org/onlinepubs/9699919799/basedefs/V1_chap04.html) |
| `glob` | `Glob`, `GlobSet`, `**`, character classes, `{a,b}` alternation, hidden-dot guard, Unicode fold | [POSIX fnmatch](https://pubs.opengroup.org/onlinepubs/9699919799/utilities/V3_chap02.html#tag_18_13) |
| `ignore` | `.gitignore` / `.moonignore` `IgnoreMatcher`, negation, directory-only, parent exclusion | [git-gitignore](https://git-scm.com/docs/gitignore) |

## Install

```bash
moon add moonbitstack/moonglob
```

## Conformance

- Path normalization, `jail_resolve` traversal guards, glob automata, and `.gitignore` precedence verified with Z3 (`scripts/verify_formal.py`) and 4-target tests.

## Licence

Apache-2.0. See [LICENSE](LICENSE).
