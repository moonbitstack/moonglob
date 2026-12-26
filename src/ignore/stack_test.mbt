// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
struct MaxDepthExtFilter {
  max_depth : Int32
  deny_ext : String
}

///|
impl @ignore.PathFilter for MaxDepthExtFilter with fn filter_path(
  self,
  path,
  is_dir~,
) {
  let _ = is_dir
  if path.segments().length() > self.max_depth {
    return @ignore.Deny
  }
  if path.ext() == self.deny_ext {
    return @ignore.Deny
  }
  @ignore.Neutral
}

///|
test "IgnoreStack COW push_dir, pop_dir, and fork isolation" {
  let stack = @ignore.IgnoreStack::empty()
  stack.push_dir("", "*.log\ntarget/\n")
  stack.push_dir("packages/web", "dist/\n!debug.log\n")
  assert_eq(stack.depth(), 2)
  assert_true(stack.is_ignored("root.log"))
  assert_false(stack.is_ignored("packages/web/debug.log"))
  assert_true(stack.is_ignored("packages/web/dist/app.js"))
  assert_false(stack.is_ignored("packages/api/dist/app.js"))

  // Fork two independent workers from the same shared ancestor frames.
  let fork_a = stack.fork()
  let fork_b = stack.fork()
  fork_a.push_dir("packages/web/admin", "*.tmp\n")
  fork_b.push_dir("packages/api", "generated/\n")

  // Neither fork pollutes the other or the parent stack.
  assert_true(fork_a.is_ignored("packages/web/admin/x.tmp"))
  assert_false(fork_b.is_ignored("packages/web/admin/x.tmp"))
  assert_false(stack.is_ignored("packages/web/admin/x.tmp"))

  assert_true(fork_b.is_ignored("packages/api/generated/schema.mbt"))
  assert_false(fork_a.is_ignored("packages/api/generated/schema.mbt"))
  assert_false(stack.is_ignored("packages/api/generated/schema.mbt"))

  // Pop restores parent rules cleanly.
  assert_true(stack.pop_dir())
  assert_eq(stack.depth(), 1)
  assert_true(stack.is_ignored("packages/web/debug.log"))
  assert_false(stack.is_ignored("packages/web/dist/app.js"))
  assert_true(stack.pop_dir())
  assert_false(stack.pop_dir())
}

///|
test "OverrideMatcher and FilterChain compose Whitelist above gitignore" {
  let ov = @ignore.OverrideMatcher::empty()
  ov.add("*.mbt")
  ov.add("!target/**")
  ov.add("dist/bundle.js")
  assert_eq(ov.rule_count(), 3)
  assert_eq(ov.decide("src/lib.mbt"), @ignore.Whitelist)
  assert_eq(ov.decide("target/debug/app"), @ignore.Ignore)
  assert_eq(ov.decide("dist/bundle.js"), @ignore.Whitelist)
  assert_eq(ov.decide("docs/notes.txt"), @ignore.Neutral)

  // OverrideMatcher explicitly admits `dist/bundle.js` even though .gitignore ignores `dist/`.
  let gitignore = @ignore.IgnoreMatcher::parse("dist/\n*.tmp\n")
  let custom : MaxDepthExtFilter = { max_depth: 3, deny_ext: "bak", }
  let chain = @ignore.FilterChain::of(ov).or_else(gitignore).and_then(custom)

  assert_eq(chain.eval(@path.FsPath::parse("dist/bundle.js")), @ignore.Allow)
  assert_eq(chain.eval(@path.FsPath::parse("dist/other.js")), @ignore.Deny)
  assert_eq(chain.eval(@path.FsPath::parse("src/main.bak")), @ignore.Deny)
  assert_eq(chain.eval(@path.FsPath::parse("a/b/c/d.txt")), @ignore.Deny)
  assert_eq(chain.eval(@path.FsPath::parse("src/lib.mbt")), @ignore.Allow)
}

///|
test "walk_virtual prunes excluded directories with strictly zero list_children calls" {
  let ign = @ignore.IgnoreMatcher::parse("node_modules/\ntarget/\n*.tmp\n")
  let calls : Map[String, Int32] = Map([])
  let list_children = fn(dir : @path.FsPath) -> Array[(String, Bool, String)] {
    let key = dir.to_posix_string()
    calls[key] = calls.get(key).unwrap_or(0) + 1
    match key {
      "." =>
        [
          ("src", true, "dir"),
          ("node_modules", true, "dir"),
          ("target", true, "dir"),
          ("README.md", false, "file"),
          ("scratch.tmp", false, "file"),
        ]
      "src" => [("lib.mbt", false, "file"), ("sub", true, "dir")]
      "src/sub" => [("mod.mbt", false, "file")]
      "node_modules" => [("leftpad", true, "dir")]
      "node_modules/leftpad" => [("index.js", false, "file")]
      "target" => [("release", true, "dir")]
      _ => []
    }
  }
  let root = @path.FsPath::parse(".")
  let visited = @ignore.walk_virtual(root, list_children, ign)
    .collect()
    .map(fn(pair) { pair.0.to_posix_string() })
  assert_eq(visited, [
    "src", "src/lib.mbt", "src/sub", "src/sub/mod.mbt", "README.md",
  ])
  // Strictly zero calls on pruned subtrees!
  assert_eq(calls.get("node_modules"), None)
  assert_eq(calls.get("node_modules/leftpad"), None)
  assert_eq(calls.get("target"), None)
  assert_eq(calls.get("."), Some(1))
  assert_eq(calls.get("src"), Some(1))
  assert_eq(calls.get("src/sub"), Some(1))

  // Custom PathFilter works identically with walk_virtual.
  let depth_filter : MaxDepthExtFilter = { max_depth: 1, deny_ext: "tmp", }
  let shallow_calls : Map[String, Int32] = Map([])
  let shallow_list = fn(dir : @path.FsPath) -> Array[(String, Bool, String)] {
    let key = dir.to_posix_string()
    shallow_calls[key] = shallow_calls.get(key).unwrap_or(0) + 1
    match key {
      "." => [("src", true, "dir"), ("keep.mbt", false, "file")]
      "src" => [("deep", true, "dir"), ("ok.mbt", false, "file")]
      "src/deep" => [("never.mbt", false, "file")]
      _ => []
    }
  }
  let shallow = @ignore.walk_virtual(root, shallow_list, depth_filter)
    .collect()
    .map(fn(pair) { pair.0.to_posix_string() })
  assert_eq(shallow, ["src", "keep.mbt"])
  assert_eq(shallow_calls.get("src/deep"), None)
}
