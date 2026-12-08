---
name: moonglob
description: "Normalize POSIX and Windows paths, guard sandboxes against directory traversal with jail_resolve, compile linear-time wildcard and globstar patterns with Glob/GlobSet, and evaluate .gitignore or .moonignore rules using moonbitstack/moonglob in MoonBit."
---

# moonglob

```bash
moon add moonbitstack/moonglob
```

Zero-I/O path algebra, sandbox traversal guards, globs, and `.gitignore` rule evaluation.

## Sandbox resolution

```moonbit
test "jail resolve" {
  assert_eq(@moonglob.jail_resolve("/var/www", "assets/../css/app.css"), "/var/www/css/app.css")
  assert_eq(@moonglob.normalize_path("c:/proj/a/../b.mbt", flavor=Windows), "C:\\proj\\b.mbt")
}
```

## Globs and `.gitignore` rules

```moonbit
test "glob and ignore" {
  assert_true(@moonglob.glob_match("src/{lib,main}.mbt", "src/lib.mbt"))
  let m = @moonglob.IgnoreMatcher::parse("*.log\n!audit.log\ntarget/\n")
  assert_true(m.is_ignored("run.log"))
  assert_false(m.is_ignored("audit.log"))
  assert_true(m.is_ignored("target/build", is_dir=true))
}
```
