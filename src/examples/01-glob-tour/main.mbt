// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn main {
  try {
    let jailed = @moonglob.jail_resolve("/srv/repo", "src/pkg/../lib.mbt")
    println("jailed=\{jailed}")
    let hit = @moonglob.glob_match("src/**/*.mbt", "src/sub/lib.mbt")
    println("glob=\{hit}")
    let matcher = @moonglob.IgnoreMatcher::parse("target/\n*.tmp\n!keep.tmp\n")
    println(
      "ignored=\{matcher.is_ignored("debug.tmp")} keep=\{matcher.is_ignored("keep.tmp")}",
    )
  } catch {
    err => println("error: \{err}")
  }
}
