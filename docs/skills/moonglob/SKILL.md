---
name: moonglob
description: "Normalize POSIX and Windows paths, guard sandboxes against traversal with jail_resolve, compile glob patterns with Glob and GlobSet, and evaluate .gitignore rules with IgnoreMatcher using moonbitstack/moonglob."
---

# moonglob

```bash
moon add moonbitstack/moonglob
```

Zero-I/O path algebra, traversal guards, glob matching and layered ignore rules.

## Paths and sandboxing

```moonbit
test "paths and jail" {
  let parsed = @moonglob.FsPath::parse("/var/log/./app/../app.log")
  assert_eq(parsed.normalize().to_posix_string(), "/var/log/app.log")
  assert_eq(parsed.normalize().stem(), "app")
  assert_eq(parsed.normalize().ext(), "log")
  assert_eq(
    @moonglob.jail_resolve("/srv/repo", "src/./lib/../main.mbt"),
    "/srv/repo/src/main.mbt",
  )
  let win = @moonglob.FsPath::parse("c:/proj/a/../b.mbt", flavor=@path.Windows)
  assert_eq(win.normalize().to_native_string(), "C:\\proj\\b.mbt")
}
```

- `jail_resolve(root, untrusted, flavor?)` accepts only relative untrusted input and refuses absolute overrides, NUL bytes, intermediate escapes and Windows reserved device names; catch `@path.SandboxEscape`, `@path.NullByte` or `@path.InvalidPath` from `moonbitstack/moonglob/path`.
- `FsPath::parse` preserves a trailing separator in `has_trailing_sep`; `normalize` collapses `.` and `..` and clamps excess `..` at an anchored root.

## Globs

```moonbit
test "globs" {
  assert_true(@moonglob.glob_match("src/**/*.mbt", "src/a/b/c.mbt"))
  assert_false(@moonglob.glob_match("*.env", ".env"))
  let set = @moonglob.GlobSet::compile([
    "src/**/*.mbt", "tests/*.mbt", "README.md",
  ])
  assert_eq(set.length(), 3)
  assert_eq(set.matching_indices("src/lib.mbt"), [0])
  assert_true(set.matches("README.md"))
}
```

- Default `Options` are strict: case-sensitive, `*` and `?` do not cross `/`, and wildcards skip leading dots. Pass `options={ case_insensitive: true, dot: true, literal_separator: true }` to relax one behavior at a time.
- `**` matches zero or more directory levels; `{a,b}` expands alternations; `[!0-9]` negates a class. Compile errors surface as `@glob.UnclosedClass`, `@glob.UnclosedAlternation`, `@glob.InvalidRange`, `@glob.EmptyPattern` or `@glob.InvalidRegex`.

## Ignore rules

```moonbit
test "ignore rules" {
  let m = @moonglob.IgnoreMatcher::parse("*.log\n!audit.log\ntarget/\n")
  assert_true(m.is_ignored("run.log"))
  assert_false(m.is_ignored("audit.log"))
  assert_true(m.is_ignored("target/build", is_dir=true))
  assert_true(m.is_ignored("target", is_dir=true))
  assert_false(m.is_ignored("target", is_dir=false))
  let d = m.decide("audit.log")
  assert_true(d.negated)
  assert_eq(d.matched_line, Some(2))
}
```

- Rules follow gitignore text: later rules win, `!` negates, a trailing `/` restricts to directories, a leading or interior `/` anchors to the root, and escaped `\#`, `\!`, `\{` are literals.
- An ignored ancestor directory always excludes its children; re-include the directory (`!dir/`) before un-ignoring a path inside it.
- Use `IgnoreMatcher::empty()` plus `add_lines` to append rule sets incrementally; line numbers keep counting raw lines including comments and blanks.

## Facade

Import `moonbitstack/moonglob` for `glob_match`, `jail_resolve`, `join_path`, `normalize_path` and all data types. Import `moonbitstack/moonglob/path`, `/glob` or `/ignore` when matching their concrete `Refused` error variants.
