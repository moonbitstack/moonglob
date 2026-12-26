---
name: moonglob
description: "Normalize POSIX and Windows paths, guard sandboxes with typestate Jail/JailedPath and jail_resolve, compile single-pass globs with captures and GlobSet/TaggedGlobSet, and evaluate layered .gitignore, COW IgnoreStack, OverrideMatcher, and zero-IO walk_virtual filters using moonbitstack/moonglob."
---

# moonglob

```bash
moon add moonbitstack/moonglob
```

Zero-I/O path algebra, typestate sandbox guards, single-pass glob matching with captures and partitioning, and layered ignore/override tree filtering.

## Paths and typestate sandboxing

```moonbit
test "paths and jail" {
  let parsed = @moonglob.FsPath::parse("/var/log/./app/../app.log")
  let norm = parsed.normalize()
  assert_eq(norm.to_posix_string(), "/var/log/app.log")
  assert_eq(norm[0], "var")
  assert_eq(norm.stem(), "app")
  assert_eq(norm.ext(), "log")
  assert_eq(@moonglob.normalize_slashes("a\\\\b//c"), "a/b/c")
  assert_eq(@moonglob.strip_prefix("/var/log/app.log", "/var"), Some("log/app.log"))

  let opts = @moonglob.JailOptions::resolve(unicode_nfc=true, max_depth=64)
  let jail = @moonglob.Jail::new("/srv/repo", options=opts)
  let verified = jail.resolve("src/./lib/../main.mbt")
  assert_eq(verified.to_posix_string(), "/srv/repo/src/main.mbt")
  assert_eq(verified.rel_path().to_posix_string(), "src/main.mbt")
  assert_true(@moonglob.is_safe_archive_entry("src/main.mbt"))
  assert_false(@moonglob.is_safe_archive_entry("file.txt:$DATA"))

  let win = @moonglob.FsPath::parse("c:/proj/a/../b.mbt", flavor=@path.Windows)
  assert_eq(win.normalize().to_native_string(), "C:\\proj\\b.mbt")
}
```

- `Jail::new(root, flavor?, options?)` + `Jail::resolve(untrusted)` returns an unforgeable `JailedPath` witness; `jail_resolve(root, untrusted, flavor?)` is the string convenience wrapper. Both refuse NUL bytes, mid-path `..` escapes, absolute/drive/UNC/`\\?\`/`\\.\` overrides, NTFS `:$DATA` alternate data streams, and Windows reserved device names (`CON`, `NUL`, `COM1`–`9`, `LPT1`–`9`, `COM¹`/`LPT²`).
- Configure depth/byte caps, cross-platform Windows guarding, and `@moonucd` Unicode NFC folding via `@moonglob.JailOptions::resolve(...)`.
- `FsPath` supports `path[i]` segment indexing, `ancestors()`, `components()`, `common_prefix`, `strip_prefix`, `starts_with`, `ends_with`, `with_ext`, `with_file_name`, `Compare`, `Hash`, `ToJson`, and `FromJson`.

## Globs, captures, partitioning, and sets

```moonbit
test "globs and sets" {
  assert_true(@moonglob.glob_match("src/**/*.mbt", "src/a/b/c.mbt"))
  assert_false(@moonglob.glob_match("*.env", ".env"))
  assert_true(
    @moonglob.glob_match(
      "*.env",
      ".env",
      options=@moonglob.Options::resolve(dot=true),
    ),
  )

  let g = @moonglob.Glob::compile("src/**/test_*.mbt")
  let (base, rem) = g.partition()
  assert_eq(base.to_posix_string(), "src")
  assert_eq(rem.pattern(), "**/test_*.mbt")
  let caps = g.captures("src/a/b/test_foo.mbt").unwrap()
  assert_eq(caps[1], "a/b")
  assert_eq(caps.expand("out/$1/$2.mjs"), "out/a/b/foo.mjs")

  let tagged : @moonglob.TaggedGlobSet[String] = @moonglob.TaggedGlobSet::new()
  tagged.add_pattern("**/*.mbt", "mbt")
  tagged.add_pattern("src/**", "src")
  assert_eq(tagged.matching_tags("src/lib.mbt").to_owned(), ["mbt", "src"])
}
```

- Use `Options::resolve(case_insensitive?, dot?, literal_separator?, max_alternations?)` to merge flags through `@moonknob.Merge`. Brace expansions exceeding `max_alternations` (default `4096`) immediately raise `@glob.Exceeded`.
- `Glob` supports full POSIX character classes (`[[:alpha:]]`..`[[:xdigit:]]`), `Glob::captures` + `expand`, `Glob::partition` + `has_glob_meta`, boolean combinators `Glob::{any, all, not_}`, and `Refused::diagnostic(pattern)`.
- `GlobSet`, `GlobSetBuilder`, and `TaggedGlobSet[T]` partition rules into literal/extension/basename/prefix hash buckets plus a single-pass union finite automaton.

## Layered ignore rules, overrides, and virtual tree pruning

```moonbit
test "ignore stack, overrides, and walk_virtual" {
  let stack = @moonglob.IgnoreStack::empty()
  stack.push_dir("", "*.log\ntarget/\n")
  let child = stack.fork()
  child.push_dir("pkg", "!debug.log\n")
  assert_false(child.is_ignored("pkg/debug.log"))
  assert_true(stack.is_ignored("pkg/debug.log"))

  let ov = @moonglob.OverrideMatcher::empty()
  ov.add("target/keep.bin")
  let chain = @moonglob.FilterChain::of(ov).or_else(stack)
  assert_eq(
    chain.eval(@moonglob.FsPath::parse("target/keep.bin")),
    @ignore.Allow,
  )

  let root = @moonglob.FsPath::parse(".")
  let tree = fn(dir : @moonglob.FsPath) -> Array[(String, Bool, String)] {
    match dir.to_posix_string() {
      "." => [("src", true, "d"), ("target", true, "d")]
      "src" => [("lib.mbt", false, "f")]
      _ => []
    }
  }
  let visited = @moonglob.walk_virtual(root, tree, stack)
    .collect()
    .map(fn(p) { p.0.to_posix_string() })
  assert_eq(visited, ["src", "src/lib.mbt"])
}
```

- `IgnoreStack` provides $O(1)$ copy-on-write `fork()` alongside `push_dir`/`pop_dir` without polluting sibling or parent rule layers.
- `OverrideMatcher` yields `Whitelist | Ignore | Neutral` and composes with `IgnoreMatcher`, `IgnoreStack`, `Glob`, `GlobSet`, and user-defined `pub(open) trait PathFilter` types via `FilterChain::or_else` and `FilterChain::and_then`.
- `walk_virtual` prunes any directory where `filter.filter_path` returns `Deny` before invoking `list_children`.

## Facade

Import `moonbitstack/moonglob` for all types, traits, and helpers. Import `moonbitstack/moonglob/path`, `/glob`, or `/ignore` directly when pattern-matching concrete `Refused` error variants or `FilterVerdict` / `Flavor` constructors.
