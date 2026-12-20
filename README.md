<div align="center">
  <img src="docs/assets/logo.svg" width="88" height="88" alt="moonglob logo">
  <h1>moonglob</h1>
  <p><strong>Zero-I/O path algebra, sandbox traversal guards, globs, and <code>.gitignore</code> matching for MoonBit.</strong></p>
  <p>
    <a href="https://moonbitstack.github.io/moonglob/">Home</a> ·
    <a href="https://moonbitstack.github.io/moonglob/guide.html">Guide</a> ·
    <a href="https://moonbitstack.github.io/moonglob/api.html">API</a> ·
    <a href="https://mooncakes.io/docs/moonbitstack/moonglob">mooncakes</a>
  </p>
</div>

---

`moonglob` works on path strings without touching a filesystem. Parse POSIX and Windows paths into a root and segments, fold `.` and `..`, fence untrusted input inside a directory jail, compile wildcards and globstars into finite automata, and layer `.gitignore`-style rules with Git precedence. Every result is a pure function of its inputs.

## What it does

- **Path algebra.** `FsPath` parses POSIX and Windows paths (drive letters, UNC shares, `\\?\` prefixes, mixed separators), normalises lexically, joins, diffs, and extracts parent, basename, stem and extension.
- **Sandbox guard.** `jail_resolve` walks an untrusted relative path step by step and refuses any attempt to escape above the root — including intermediate `..` steps that look harmless after re-entry — along with NUL bytes, absolute overrides, and Windows reserved device names.
- **Glob engine.** `Glob` lowers `*`, `?`, `[a-z]`, `[!...]`, `**` and `{a,b}` into linear-time automata with optional dot matching, literal separators and Unicode case folding. `GlobSet` scans one candidate against many patterns and reports every hit.
- **Ignore rules.** `IgnoreMatcher` evaluates `.gitignore` / `.moonignore` text with last-match-wins negation, anchored leading slashes, trailing-slash directory rules, escaped literals and ancestor exclusion.

## Install

```bash
moon add moonbitstack/moonglob
```

## Quick start

```moonbit
// Fold a path and fence untrusted input without touching disk.
assert_eq(@moonglob.normalize_path("/a/b/../c/"), "/a/c/")
assert_eq(
  @moonglob.jail_resolve("/srv/repo", "src/./lib/../main.mbt"),
  "/srv/repo/src/main.mbt",
)

// Compile a set of globs once and match paths in one pass.
let set = @moonglob.GlobSet::compile(["src/**/*.mbt", "tests/*.mbt"])
assert_true(set.matches("src/core/lib.mbt"))
assert_eq(set.matching_indices("src/core/lib.mbt"), [0])

// Apply .gitignore precedence with negation and directory-only rules.
let rules = @moonglob.IgnoreMatcher::parse("build/\n!build/keep.txt\n*.tmp\n")
assert_true(rules.is_ignored("build/keep.txt"))
assert_true(rules.is_ignored("a/b/scratch.tmp"))
```

## Packages

| Package | Responsibility | Spec |
|:--|:--|:--|
| `moonbitstack/moonglob` | Facade re-exporting the full surface from one import | — |
| `moonbitstack/moonglob/path` | POSIX & Windows `FsPath`, normalisation, relative diffs, `jail_resolve` | POSIX.1-2017 |
| `moonbitstack/moonglob/glob` | `Glob`, `GlobSet`, options, globstar, classes, braces, folding | POSIX fnmatch |
| `moonbitstack/moonglob/ignore` | `IgnoreMatcher`, `Decision`, layered ignore precedence | gitignore |

## Windows paths and refusals

```moonbit
let win = @moonglob.FsPath::parse(
  "c:/proj/sub/../src\\main.mbt", flavor=@path.Windows,
)
assert_eq(win.normalize().to_native_string(), "C:\\proj\\src\\main.mbt")

let refused = try {
  let _ = @moonglob.jail_resolve("/srv/repo", "../secret")
  false
} catch {
  @path.SandboxEscape(_) => true
  _ => false
}
assert_true(refused)
```

## Behaviour notes

- **Flavors.** `Flavor::Posix` is the default and treats only `/` as a separator. `Flavor::Windows` accepts both separators, upper-cases drive letters, supports `\\?\UNC\server\share` and rejects drive-relative paths such as `C:file` or invalid device names inside `jail_resolve`.
- **Glob defaults.** `Options::default()` is strict: case-sensitive, wildcards never cross `/`, and wildcards do not match a leading `.`. Turn `dot` on for hidden names, or `literal_separator` off to let `*` and `?` match `/`.
- **Ignore precedence.** Later rules override earlier ones, except that an ignored ancestor directory always excludes its subtree. Re-include the parent directory with `!dir/` before un-ignoring a child.
- **Errors.** Path operations raise `@path.Refused` (`NullByte`, `SandboxEscape`, `InvalidPath`); glob compilation raises `@glob.Refused` (`UnclosedClass`, `UnclosedAlternation`, `InvalidRange`, `EmptyPattern`, `InvalidRegex`). Import the subpackage to match concrete variants.
- **Zero I/O.** No filesystem, sockets, clocks or global state are used; all entry points are safe on every target.

## Learn more

- [Field guide](https://moonbitstack.github.io/moonglob/guide.html) — seven progressive stops with compilable snippets and measured output.
- [API reference](https://moonbitstack.github.io/moonglob/api.html) — every public type, function, method and variant.
- [Wilderness bench](https://moonbitstack.github.io/moonglob/demo.html) — four live stations running the compiled engine in the browser.

## Conformance

CI verifies all targets on `ubuntu-26.04`, `macos-26`, and `windows-2025`, and runs a parallel `conformance` job covering `scripts/verify_formal.py`, `moon test` conformance suite.

## Licence

Apache-2.0. See [LICENSE](LICENSE).
