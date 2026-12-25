// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "gitignore negation, dir-only, anchored vs unanchored, and escapes" {
  let m = @ignore.IgnoreMatcher::parse(
    "# Generated artifacts\n*.o\n!keep.o\nbuild/\n!build/important.txt\n/TODO\n\\#hash.txt\n\\!bang.txt\nspace\\ \n{literal}.txt\n",
  )
  assert_true(m.is_ignored("src/main.o"))
  assert_false(m.is_ignored("src/keep.o"))
  assert_true(m.is_ignored("build", is_dir=true))
  // File named `build` is not ignored by `build/`.
  assert_false(m.is_ignored("build", is_dir=false))
  // Parent directory `build/` stays ignored, so child negation cannot re-include it.
  assert_true(m.is_ignored("build/important.txt"))
  // Anchored `/TODO` ignores root only, not nested docs/TODO.
  assert_true(m.is_ignored("TODO"))
  assert_false(m.is_ignored("docs/TODO"))
  // Escaped leading `#`, `!`, trailing escaped space, and literal `{...}`.
  assert_true(m.is_ignored("#hash.txt"))
  assert_true(m.is_ignored("!bang.txt"))
  assert_true(m.is_ignored("space "))
  assert_false(m.is_ignored("space"))
  assert_true(m.is_ignored("dir/{literal}.txt"))
}

///|
test "gitignore re-included parent directory allows child unignore" {
  let m = @ignore.IgnoreMatcher::parse(
    "build/\n!build/\nbuild/*\n!build/keep.txt\n",
  )
  assert_false(m.is_ignored("build", is_dir=true))
  assert_true(m.is_ignored("build/drop.txt"))
  assert_false(m.is_ignored("build/keep.txt"))
  let d = m.decide("build/keep.txt")
  assert_true(d.negated)
  assert_eq(d.matched_line, Some(4))
}

///|
test "gitignore matches hidden files matching wildcard" {
  let m = @ignore.IgnoreMatcher::parse("*.swp\n")
  assert_true(m.is_ignored(".secret.swp"))
  assert_true(m.is_ignored("nested/.draft.swp"))
}

///|
test "scoped nested subdirectory .gitignore rules and negations" {
  let m = @ignore.IgnoreMatcher::parse("*.log\n")
  m.add_scoped_lines("packages/web", "dist/\n!debug.log\n")
  // Root rule still applies outside packages/web
  assert_true(m.is_ignored("root.log"))
  assert_true(m.is_ignored("packages/api/debug.log"))
  // Subdirectory negation applies only inside packages/web
  assert_false(m.is_ignored("packages/web/debug.log"))
  // Subdirectory dist/ applies only inside packages/web
  assert_true(m.is_ignored("packages/web/dist/app.js"))
  assert_false(m.is_ignored("packages/api/dist/app.js"))
}
