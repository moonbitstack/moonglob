// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "facade end-to-end jail, glob, and gitignore workflow" {
  let resolved = @moonglob.jail_resolve(
    "/workspace/repo", "src/./sub/../lib.mbt",
  )
  assert_eq(resolved, "/workspace/repo/src/lib.mbt")

  assert_true(@moonglob.glob_match("src/{lib,main}.mbt", "src/lib.mbt"))

  let ign = @moonglob.IgnoreMatcher::parse("target/\n*.log\n!keep.log\n")
  assert_true(ign.is_ignored("target/debug", is_dir=true))
  assert_false(ign.is_ignored("keep.log"))
  assert_eq(@moonglob.replace_ext("src/lib.mbt", "js"), "src/lib.js")
  assert_eq(@moonglob.replace_ext("src/lib.mbt", ""), "src/lib")
}
