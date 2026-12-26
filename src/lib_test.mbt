// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "facade end-to-end jail, glob, and gitignore workflow" {
  let resolved = @moonglob.jail_resolve(
    "/workspace/repo", "src/./sub/../lib.mbt",
  )
  assert_eq(resolved, "/workspace/repo/src/lib.mbt")

  let jail = @moonglob.Jail::new("/workspace/repo")
  let verified = jail.resolve("src/lib.mbt")
  assert_eq(verified.rel_path().to_posix_string(), "src/lib.mbt")
  assert_true(@moonglob.is_safe_archive_entry("src/lib.mbt"))
  assert_false(@moonglob.is_safe_archive_entry("../escape"))
  assert_eq(@moonglob.normalize_slashes("a\\\\b//c"), "a/b/c")
  assert_eq(@moonglob.strip_prefix("/a/b/c.mbt", "/a/b"), Some("c.mbt"))

  assert_true(@moonglob.glob_match("src/{lib,main}.mbt", "src/lib.mbt"))
  assert_true(@moonglob.has_glob_meta("src/*.mbt"))

  let g = @moonglob.Glob::compile("src/**/test_*.mbt")
  let (base, rem) = g.partition()
  assert_eq(base.to_posix_string(), "src")
  assert_eq(rem.pattern(), "**/test_*.mbt")
  let caps = g.captures("src/a/test_x.mbt").unwrap()
  assert_eq(caps.expand("$1/$2"), "a/x")

  let tagged : @moonglob.TaggedGlobSet[String] = @moonglob.TaggedGlobSet::new()
  tagged.add_pattern("**/*.mbt", "mbt")
  assert_eq(tagged.matching_tags("src/lib.mbt").to_owned(), ["mbt"])

  let ign = @moonglob.IgnoreMatcher::parse("target/\n*.log\n!keep.log\n")
  assert_true(ign.is_ignored("target/debug", is_dir=true))
  assert_false(ign.is_ignored("keep.log"))
  assert_eq(@moonglob.replace_ext("src/lib.mbt", "js"), "src/lib.js")
  assert_eq(@moonglob.replace_ext("src/lib.mbt", ""), "src/lib")

  let ov = @moonglob.OverrideMatcher::empty()
  ov.add("target/keep.bin")
  let chain = @moonglob.FilterChain::of(ov).or_else(ign)
  assert_eq(
    chain.eval(@moonglob.FsPath::parse("target/keep.bin")),
    @ignore.Allow,
  )
}
