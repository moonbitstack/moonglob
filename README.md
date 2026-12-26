<div align="center">
  <img src="docs/assets/logo.svg" width="88" height="88" alt="moonglob logo">
  <h1>moonglob</h1>
  <p><strong>Zero-I/O path algebra, typestate sandbox guards, single-pass globs, and layered <code>.gitignore</code> filtering for MoonBit.</strong></p>
  <p>
    <a href="https://moonbitstack.github.io/moonglob/">Home</a> ·
    <a href="https://moonbitstack.github.io/moonglob/guide.html">Guide</a> ·
    <a href="https://moonbitstack.github.io/moonglob/api.html">API</a> ·
    <a href="https://mooncakes.io/docs/moonbitstack/moonglob">mooncakes</a>
  </p>
</div>

---

`moonglob` works on path strings without touching a filesystem. Parse POSIX and Windows paths into a root and segments, fold `.` and `..`, fence untrusted input inside an unforgeable typestate directory jail, compile wildcards and globstars into single-pass finite automata with capture extraction and static-prefix partitioning, and layer `.gitignore`, `.moonignore`, and CLI override filters with zero-I/O virtual tree pruning. Every result is a pure function of its inputs.

## What it does

- **Path algebra.** `FsPath` parses POSIX and Windows paths (drive letters, UNC shares, `\\?\` prefixes, mixed separators), normalises lexically, joins, diffs, indexes segments (`path[i]`), iterates `ancestors()` and `components()`, computes `common_prefix` / `strip_prefix`, and ships `normalize_slashes` and `is_safe_archive_entry`.
- **Typestate sandbox guard.** `Jail::new` and `Jail::resolve` return an unforgeable `JailedPath` witness after refusing mid-path `..` escapes, NUL bytes, absolute/drive/UNC/`\\?\`/`\\.\` overrides, NTFS `:$DATA` alternate data streams, Windows reserved device names (`CON`, `NUL`, `COM1`–`9`, `LPT1`–`9`, plus ISO-8859-1 superscripts `COM¹`/`LPT²`), depth/byte ceilings, and optional `@moonucd` Unicode NFC normalization via `@moonknob` `JailOptions`.
- **Single-pass glob engine & algebra.** `Glob` lowers `*`, `?`, `[a-z]`, `[!...]`, full POSIX classes (`[[:alpha:]]`..`[[:xdigit:]]`), `**`, and brace alternations `{a,b}` with a `max_alternations` fuse (`Exceeded`) into linear-time automata. Extract matched wildcard groups via `Glob::captures` + `expand`, split invariant roots with `Glob::partition`, compose with `Glob::{any, all, not_}`, and match thousands of patterns in one pass with bucket-prefiltered `GlobSet` / `GlobSetBuilder` / `TaggedGlobSet[T]`.
- **Layered ignore, overrides & virtual tree pruning.** `IgnoreMatcher` and COW `IgnoreStack` (`push_dir`/`pop_dir`/`fork`) enforce Git last-match-wins and parent-exclusion precedence; `OverrideMatcher` layers CLI whitelists and exclusions on top via open `PathFilter` + `FilterChain` (`or_else`/`and_then`); `walk_virtual` prunes excluded subtrees before calling `list_children`.

## Install

```bash
moon add moonbitstack/moonglob
```

## Quick start

```moonbit
// Fold a path and fence untrusted input into an unforgeable JailedPath witness.
assert_eq(@moonglob.normalize_path("/a/b/../c/"), "/a/c/")
let jail = @moonglob.Jail::new("/srv/repo")
let safe = jail.resolve("src/./lib/../main.mbt")
assert_eq(safe.to_posix_string(), "/srv/repo/src/main.mbt")
assert_eq(safe.rel_path().to_posix_string(), "src/main.mbt")
assert_true(@moonglob.is_safe_archive_entry("src/main.mbt"))
assert_false(@moonglob.is_safe_archive_entry("..\\..\\evil"))

// Partition a static root, capture wildcard slices, and match many globs in one pass.
let g = @moonglob.Glob::compile("src/**/test_*.mbt")
let (base, rem) = g.partition()
assert_eq(base.to_posix_string(), "src")
assert_eq(rem.pattern(), "**/test_*.mbt")
let caps = g.captures("src/a/b/test_foo.mbt").unwrap()
assert_eq(caps.expand("out/$1/$2.mjs"), "out/a/b/foo.mjs")

let tagged : @moonglob.TaggedGlobSet[String] = @moonglob.TaggedGlobSet::new()
tagged.add_pattern("**/*.mbt", "moonbit")
tagged.add_pattern("src/**", "source")
assert_eq(tagged.matching_tags("src/core/lib.mbt").to_owned(), [
  "moonbit", "source",
])

// Layer CLI overrides above .gitignore and prune virtual directory trees.
let rules = @moonglob.IgnoreMatcher::parse("build/\n!build/keep.txt\n*.tmp\n")
assert_true(rules.is_ignored("build/keep.txt"))
assert_true(rules.is_ignored("a/b/scratch.tmp"))

let ov = @moonglob.OverrideMatcher::empty()
ov.add("build/keep.txt")
let chain = @moonglob.FilterChain::of(ov).or_else(rules)
assert_eq(
  chain.eval(@moonglob.FsPath::parse("build/keep.txt")),
  @ignore.Allow,
)
```

## Packages

| Package | Responsibility | Spec |
|:--|:--|:--|
| `moonbitstack/moonglob` | Facade re-exporting the full surface from one import | — |
| `moonbitstack/moonglob/path` | POSIX & Windows `FsPath`, normalisation, relative diffs, `Jail`/`JailedPath`, `JailOptions`, `jail_resolve` | POSIX.1-2017 |
| `moonbitstack/moonglob/glob` | `Glob`, `GlobCaptures`, `GlobSet`, `GlobSetBuilder`, `TaggedGlobSet`, `Options`, `Diagnostic` | POSIX fnmatch |
| `moonbitstack/moonglob/ignore` | `IgnoreMatcher`, COW `IgnoreStack`, `OverrideMatcher`, `PathFilter`, `FilterChain`, `walk_virtual` | gitignore |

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

- **Flavors.** `Flavor::Posix` is the default and treats only `/` as a separator. `Flavor::Windows` accepts both separators, upper-cases drive letters, supports `\\?\UNC\server\share` and rejects drive-relative paths such as `C:file` or invalid device names inside `Jail::resolve` / `jail_resolve`.
- **Glob defaults.** `Options::default()` is strict: case-sensitive, wildcards never cross `/`, wildcards do not match a leading `.`, and `max_alternations` caps brace expansion at `4096`. Use `Options::resolve(...)` to override one flag at a time through `@moonknob.Merge`.
- **Ignore precedence.** Later rules override earlier ones, except that an ignored ancestor directory always excludes its subtree. Use `IgnoreStack::fork()` for O(1) copy-on-write sibling directory scans, or layer an `OverrideMatcher` ahead of `IgnoreMatcher` via `FilterChain::or_else`.
- **Errors.** Path operations raise `@path.Refused` (`NullByte`, `SandboxEscape`, `InvalidPath`); glob compilation raises `@glob.Refused` (`UnclosedClass`, `UnclosedAlternation`, `InvalidRange`, `EmptyPattern`, `InvalidRegex`, `Exceeded`), with `Refused::diagnostic(pattern)` formatting column-span carets.
- **Zero I/O.** No filesystem, sockets, clocks or global state are used; all entry points are safe on every target.

## Learn more

- [Field guide](https://moonbitstack.github.io/moonglob/guide.html) — seven progressive stops with compilable snippets and measured output.
- [API reference](https://moonbitstack.github.io/moonglob/api.html) — every public type, function, method and variant.
- [Wilderness bench](https://moonbitstack.github.io/moonglob/demo.html) — four live stations running the compiled engine in the browser.

## Conformance

CI verifies all targets on `ubuntu-26.04`, `macos-26`, and `windows-2025`, and runs a parallel `conformance` job covering `scripts/verify_formal.py`, `moon prove src/laws`, and the full `moon test` conformance suite.

## Licence

Apache-2.0. See [LICENSE](LICENSE).
