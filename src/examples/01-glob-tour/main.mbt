// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn main {
  try {
    let jail = @moonglob.Jail::new("/srv/repo")
    let verified = jail.resolve("src/pkg/../lib.mbt")
    println("jailed=\{verified.to_posix_string()} rel=\{verified.rel_path()}")

    let g = @moonglob.Glob::compile("src/**/test_*.mbt")
    let (base, rem) = g.partition()
    println("partition base=\{base} rem=\{rem.pattern()}")
    match g.captures("src/a/b/test_foo.mbt") {
      Some(caps) => println("expanded=\{caps.expand("out/$1/$2.mjs")}")
      None => println("no capture")
    }

    let tagged : @moonglob.TaggedGlobSet[String] = @moonglob.TaggedGlobSet::new()
    tagged.add_pattern("**/*.mbt", "moonbit")
    tagged.add_pattern("src/**", "source")
    let tags = tagged.matching_tags("src/sub/lib.mbt")
    println("tags=\{tags.length()} first=\{tags[0]}")

    let stack = @moonglob.IgnoreStack::empty()
    stack.push_dir("", "target/\n*.tmp\n")
    stack.push_dir("src", "!keep.tmp\n")
    println(
      "ignored=\{stack.is_ignored("debug.tmp")} keep=\{stack.is_ignored("src/keep.tmp")}",
    )

    let root = @moonglob.FsPath::parse(".")
    let children = fn(dir : @moonglob.FsPath) -> Array[(String, Bool, String)] {
      match dir.to_posix_string() {
        "." => [("src", true, "dir"), ("target", true, "dir")]
        "src" => [("lib.mbt", false, "file")]
        _ => []
      }
    }
    let walked = @moonglob.walk_virtual(root, children, stack).collect()
    println("walked=\{walked.length()}")
  } catch {
    err => println("error: \{err}")
  }
}
