// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "globstar matches zero or more directory levels" {
  assert_true(@glob.glob_match("**/*.mbt", "main.mbt"))
  assert_true(@glob.glob_match("**/*.mbt", "src/lib.mbt"))
  assert_true(@glob.glob_match("**/*.mbt", "src/a/b/lib.mbt"))
  assert_false(@glob.glob_match("**/*.mbt", "src/.hidden/lib.mbt"))
  assert_false(@glob.glob_match("**/*.mbt", "src/lib.mbt.bak"))

  assert_true(@glob.glob_match("a/**/b", "a/b"))
  assert_true(@glob.glob_match("a/**/b", "a/x/b"))
  assert_true(@glob.glob_match("a/**/b", "a/x/y/b"))
  assert_false(@glob.glob_match("a/**/b", "a/.x/b"))
  assert_false(@glob.glob_match("a/**/b", "ab"))

  assert_true(@glob.glob_match("a/**", "a/x"))
  assert_true(@glob.glob_match("a/**", "a/x/y"))
  assert_false(@glob.glob_match("a/**", "a"))
}

///|
test "segment wildcards stay inside one segment unless relaxed" {
  assert_true(@glob.glob_match("a/*.mbt", "a/b.mbt"))
  assert_false(@glob.glob_match("a/*.mbt", "a/b/c.mbt"))
  assert_false(@glob.glob_match("*", "a/b"))
  assert_true(@glob.glob_match("a?c", "abc"))
  assert_false(@glob.glob_match("a?c", "ac"))
  assert_false(@glob.glob_match("a?c", "a/c"))

  assert_true(
    @glob.glob_match("src/*.mbt", "src/a/b.mbt", options={
      case_insensitive: false,
      dot: false,
      literal_separator: false,
    }),
  )
  assert_true(
    @glob.glob_match("a?c", "a/c", options={
      case_insensitive: false,
      dot: false,
      literal_separator: false,
    }),
  )
}

///|
test "character classes, ranges, negation, and escapes" {
  assert_true(@glob.glob_match("[a-c]x", "bx"))
  assert_false(@glob.glob_match("[a-c]x", "dx"))
  assert_true(@glob.glob_match("[!a-c]x", "dx"))
  assert_false(@glob.glob_match("[!a-c]x", "bx"))
  assert_true(@glob.glob_match("[^a-c]x", "dx"))
  assert_true(@glob.glob_match("v[0-9].txt", "v7.txt"))
  assert_true(@glob.glob_match("a\\*b", "a*b"))
  assert_false(@glob.glob_match("a\\*b", "axb"))
  assert_true(@glob.glob_match("a\\?b", "a?b"))
  assert_false(@glob.glob_match("a\\?b", "axb"))
}

///|
test "brace alternation expands nested and literal braces" {
  assert_true(@glob.glob_match("a{b,c}e", "abe"))
  assert_true(@glob.glob_match("a{b,c}e", "ace"))
  assert_false(@glob.glob_match("a{b,c}e", "ade"))
  assert_true(@glob.glob_match("src/{a,b}/{x,y}.mbt", "src/a/y.mbt"))
  assert_true(@glob.glob_match("a{b,{c,d}}e", "ade"))
  assert_true(@glob.glob_match("src/{a/b,c}.mbt", "src/a/b.mbt"))
  assert_true(@glob.glob_match("\\{a,b\\}", "{a,b}"))
  assert_false(@glob.glob_match("\\{a,b\\}", "a"))
}

///|
test "dot guard and Unicode case folding options" {
  assert_false(@glob.glob_match("*.env", ".env"))
  assert_false(@glob.glob_match("*", ".hidden"))
  assert_true(
    @glob.glob_match("*.env", ".env", options={
      case_insensitive: false,
      dot: true,
      literal_separator: true,
    }),
  )
  assert_true(@glob.glob_match(".*", ".env"))

  assert_false(@glob.glob_match("SRC/*.MBT", "src/main.mbt"))
  assert_true(
    @glob.glob_match("SRC/*.MBT", "src/main.mbt", options={
      case_insensitive: true,
      dot: false,
      literal_separator: true,
    }),
  )
  assert_true(
    @glob.glob_match("straße/*.MBT", "STRASSE/readme.mbt", options={
      case_insensitive: true,
      dot: false,
      literal_separator: true,
    }),
  )
}

///|
test "wildmatch-style edge vectors" {
  assert_true(@glob.glob_match("*", "foo"))
  assert_true(@glob.glob_match("*", "foo.bar"))
  assert_false(@glob.glob_match("*", ".foo"))
  assert_true(@glob.glob_match("foo*bar", "foobar"))
  assert_true(@glob.glob_match("foo*bar", "fooxxxbar"))
  assert_false(@glob.glob_match("foo*bar", "foo/bar"))
  assert_false(@glob.glob_match("foo/*", "foo/"))
  assert_false(@glob.glob_match("foo/*", "foo/bar/baz"))
  assert_true(@glob.glob_match("foo/*", "foo/bar"))
  assert_true(@glob.glob_match("**", "foo/bar"))
  assert_false(@glob.glob_match("**", ".foo/bar"))
  assert_true(@glob.glob_match("**/foo", "foo"))
  assert_true(@glob.glob_match("**/foo", "a/b/foo"))
  assert_true(@glob.glob_match("a/**/b/**/c", "a/b/c"))
  assert_true(@glob.glob_match("a/**/b/**/c", "a/x/b/y/z/c"))
}

///|
test "GlobSet multiple hits, metadata, and regex source" {
  let set = @glob.GlobSet::compile([
    "**/*.mbt", "src/**", "src/glob/*.mbt", "README.md",
  ])
  assert_eq(set.length(), 4)
  assert_eq(set.matching_indices("src/glob/glob_test.mbt"), [0, 1, 2])
  assert_eq(set.matching_indices("README.md"), [3])
  assert_eq(set.matching_indices("docs/index.html"), [])
  assert_true(set.matches("README.md"))
  assert_false(set.matches("docs/index.html"))

  let g = @glob.Glob::compile("src/{a,b}.mbt")
  assert_eq(g.pattern(), "src/{a,b}.mbt")
  assert_true(g.regex_source().contains("|"))
  assert_true(g.matches("src/a.mbt"))
  assert_true(g.matches("src/b.mbt"))
  assert_false(g.matches("src/c.mbt"))
}

///|
test "compile refusals carry positions and ranges" {
  let unclosed_class = try {
    let _ = @glob.Glob::compile("abc[")
    -1
  } catch {
    @glob.UnclosedClass(i) => i
    _e => -2
  }
  assert_eq(unclosed_class, 3)

  let unclosed_alt = try {
    let _ = @glob.Glob::compile("a{b,c")
    -1
  } catch {
    @glob.UnclosedAlternation(i) => i
    _e => -2
  }
  assert_eq(unclosed_alt, 3)

  let bad_range = try {
    let _ = @glob.Glob::compile("[z-a]")
    "compiled"
  } catch {
    @glob.InvalidRange(msg) => msg
    _e => "other"
  }
  assert_eq(bad_range, "z-a")

  let empty = try {
    let _ = @glob.Glob::compile("")
    "compiled"
  } catch {
    @glob.EmptyPattern => "empty"
    _e => "other"
  }
  assert_eq(empty, "empty")
}

///|
test "backslash separators normalise in candidates" {
  assert_true(@glob.glob_match("src/**/*.mbt", "src\\a\\b\\lib.mbt"))
  assert_true(@glob.glob_match("C:/proj/*.mbt", "C:\\proj\\main.mbt"))
  assert_false(@glob.glob_match("src/*.mbt", "src\\a\\lib.mbt"))
}
