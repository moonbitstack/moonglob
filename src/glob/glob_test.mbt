// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "glob wildcards, globstar, character classes, and braces" {
  assert_true(@glob.glob_match("src/**/*.mbt", "src/main.mbt"))
  assert_true(@glob.glob_match("src/**/*.mbt", "src/a/b/c.mbt"))
  assert_false(@glob.glob_match("src/**/*.mbt", "src/.hidden/c.mbt"))
  assert_true(@glob.glob_match("src/{lib,main}.mbt", "src/lib.mbt"))
  assert_true(@glob.glob_match("src/{lib,main}.mbt", "src/main.mbt"))
  assert_false(@glob.glob_match("src/{lib,main}.mbt", "src/other.mbt"))

  assert_true(@glob.glob_match("v[0-9].txt", "v7.txt"))
  assert_false(@glob.glob_match("v[!0-9].txt", "v7.txt"))
  assert_true(@glob.glob_match("v[!0-9].txt", "va.txt"))
  assert_true(@glob.glob_match("[]a].txt", "].txt"))
}

///|
test "hidden dot file protection and Unicode case folding" {
  assert_false(@glob.glob_match("*.env", ".env"))
  assert_true(@glob.glob_match(".*", ".env"))
  assert_true(
    @glob.glob_match("*.env", ".env", options={
      case_insensitive: false,
      dot: true,
      literal_separator: true,
    }),
  )
  assert_true(
    @glob.glob_match("BUILD/*.MD", "build/readme.md", options={
      case_insensitive: true,
      dot: false,
      literal_separator: true,
    }),
  )
  assert_true(@glob.glob_match("a/**/z", "a\\x\\y\\z"))
}

///|
test "GlobSet and compile errors" {
  assert_false(@glob.glob_match("*.mbt", "src/lib.mbt"))
  let set = @glob.GlobSet::compile(["**/*.mbt", "src/**/*", "README.md"])
  assert_eq(set.length(), 3)
  assert_eq(set.matching_indices("src/lib.mbt"), [0, 1])
  assert_true(set.matches("README.md"))
  assert_false(set.matches("other.txt"))

  for bad in ["[abc", "a{b,c", "[z-a]", ""] {
    try {
      let _ = @glob.Glob::compile(bad)
      fail("expected Refused for \{bad}")
    } catch {
      @glob.UnclosedClass(_)
      | @glob.UnclosedAlternation(_)
      | @glob.InvalidRange(_)
      | @glob.EmptyPattern => ()
      e => fail("unexpected: \{e}")
    }
  }
}

///|
test "POSIX character classes and git t3070-wildmatch edge patterns" {
  assert_true(
    @glob.glob_match("file_[[:digit:]][[:digit:]].txt", "file_42.txt"),
  )
  assert_false(
    @glob.glob_match("file_[[:digit:]][[:digit:]].txt", "file_4a.txt"),
  )
  assert_true(@glob.glob_match("[[:alpha:]]*.mbt", "main.mbt"))
  assert_false(@glob.glob_match("[[:alpha:]]*.mbt", "9main.mbt"))
  assert_true(@glob.glob_match("hex_[[:xdigit:]][[:xdigit:]]", "hex_aF"))
  assert_false(@glob.glob_match("hex_[[:xdigit:]][[:xdigit:]]", "hex_g0"))
  assert_true(@glob.glob_match("[![:digit:]]*", "alpha"))
  assert_false(@glob.glob_match("[![:digit:]]*", "7alpha"))
}
