// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "anchored rules and directory-only rule edges" {
  let m = @ignore.IgnoreMatcher::parse("/build\nlogs/\n*.tmp\n")
  assert_true(m.is_ignored("build"))
  assert_false(m.is_ignored("sub/build"))
  assert_true(m.is_ignored("logs", is_dir=true))
  assert_false(m.is_ignored("logs", is_dir=false))
  assert_true(m.is_ignored("a/logs", is_dir=true))
  assert_true(m.is_ignored("a/logs/file.txt"))
  assert_true(m.is_ignored("src/main.tmp"))
  assert_false(m.is_ignored("src/main.txt"))
}

///|
test "negation, re-included parents, and inner exclusions" {
  let blocked = @ignore.IgnoreMatcher::parse("build/\n!build/keep.txt\n")
  assert_true(blocked.is_ignored("build/keep.txt"))
  let blocked_decision = blocked.decide("build/keep.txt")
  assert_eq(blocked_decision.matched_line, Some(1))
  assert_false(blocked_decision.negated)

  let opened = @ignore.IgnoreMatcher::parse(
    "build/\n!build/\nbuild/*\n!build/keep.txt\n",
  )
  assert_false(opened.is_ignored("build", is_dir=true))
  assert_true(opened.is_ignored("build/drop.txt"))
  assert_false(opened.is_ignored("build/keep.txt"))
  let d = opened.decide("build/keep.txt")
  assert_true(d.negated)
  assert_eq(d.matched_line, Some(4))
  assert_eq(d.ignored, false)

  let wildcard = @ignore.IgnoreMatcher::parse("docs/*\n!docs/api.html\n")
  assert_true(wildcard.is_ignored("docs/guide.html"))
  assert_false(wildcard.is_ignored("docs/api.html"))
}

///|
test "comments, literal escapes, and trailing spaces" {
  let m = @ignore.IgnoreMatcher::parse(
    "\\#hash.txt\n\\!bang.txt\nfoo\\ \nbar   \n  # not a comment\n",
  )
  assert_eq(m.rule_count(), 5)
  assert_true(m.is_ignored("#hash.txt"))
  assert_false(m.is_ignored("hash.txt"))
  assert_true(m.is_ignored("!bang.txt"))
  assert_true(m.is_ignored("foo "))
  assert_false(m.is_ignored("foo"))
  assert_true(m.is_ignored("bar"))
  assert_false(m.is_ignored("bar   "))
  assert_true(m.is_ignored("  # not a comment"))
  assert_false(m.is_ignored("# not a comment"))
}

///|
test "separator normalisation and empty candidates" {
  let m = @ignore.IgnoreMatcher::parse("*.tmp\ndir/\n")
  assert_true(m.is_ignored("a\\b\\c.tmp"))
  assert_true(m.is_ignored("/a/b.tmp"))
  assert_true(m.is_ignored("dir/", is_dir=true))
  assert_false(m.is_ignored("dir/", is_dir=false))
  assert_true(m.is_ignored("\\\\server\\share\\x.tmp"))
  assert_false(m.is_ignored(""))
  assert_false(m.is_ignored("/"))
  assert_false(m.decide("").ignored)
  assert_eq(m.decide("").matched_line, None)
}

///|
test "case-insensitive parsing and matching" {
  let strict = @ignore.IgnoreMatcher::parse("*.LOG\n")
  assert_true(strict.is_ignored("run.LOG"))
  assert_false(strict.is_ignored("run.log"))

  let folded = @ignore.IgnoreMatcher::parse(
    "*.LOG\n!Audit.LOG\n",
    case_insensitive=true,
  )
  assert_true(folded.is_ignored("run.log"))
  assert_false(folded.is_ignored("AUDIT.log"))
  let d = folded.decide("audit.log")
  assert_eq(d.matched_line, Some(2))
  assert_true(d.negated)
}

///|
test "add_lines keeps counting raw lines across calls" {
  let m = @ignore.IgnoreMatcher::empty()
  m.add_lines("# header\n*.tmp\n")
  m.add_lines("\n!keep.tmp\n")
  assert_eq(m.rule_count(), 2)
  let d = m.decide("keep.tmp")
  assert_eq(d.matched_line, Some(4))
  assert_true(d.negated)
  assert_false(d.ignored)
  assert_true(m.is_ignored("other.tmp"))
}

///|
test "braces are literal while classes and anchors follow glob syntax" {
  let m = @ignore.IgnoreMatcher::parse("{a,b}.txt\nf[0-9].txt\na/b\n")
  assert_true(m.is_ignored("{a,b}.txt"))
  assert_false(m.is_ignored("a.txt"))
  assert_true(m.is_ignored("f3.txt"))
  assert_false(m.is_ignored("fa.txt"))
  assert_true(m.is_ignored("a/b"))
  assert_false(m.is_ignored("x/a/b"))

  let nested = @ignore.IgnoreMatcher::parse("**/cache/\n")
  assert_true(nested.is_ignored("cache", is_dir=true))
  assert_true(nested.is_ignored("a/b/cache", is_dir=true))
  assert_false(nested.is_ignored("a/b/cache", is_dir=false))
}

///|
test "decide exposes negated matches and last-match-wins order" {
  let m = @ignore.IgnoreMatcher::parse("a.txt\n!a.txt\na.txt\n")
  let d = m.decide("a.txt")
  assert_true(d.ignored)
  assert_false(d.negated)
  assert_eq(d.matched_line, Some(3))

  let d2 = @ignore.IgnoreMatcher::parse("a.txt\n!a.txt\n").decide("a.txt")
  assert_false(d2.ignored)
  assert_true(d2.negated)
  assert_eq(d2.matched_line, Some(2))
}
