// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "FsPath derives Compare, Hash, ToJson/FromJson, indexing, ancestors, components" {
  let p = @path.FsPath::parse("/workspace/src/main.mbt")
  assert_eq(p[0], "workspace")
  assert_eq(p[1], "src")
  assert_eq(p[2], "main.mbt")

  let ancs = p.ancestors().collect().map(fn(a) { a.to_posix_string() })
  assert_eq(ancs, [
    "/workspace/src/main.mbt", "/workspace/src", "/workspace", "/",
  ])

  let rel_ancs = @path.FsPath::parse("a/b")
    .ancestors()
    .collect()
    .map(fn(a) { a.to_posix_string() })
  assert_eq(rel_ancs, ["a/b", "a", "."])

  let comps = @path.FsPath::parse("/a/./b/../c").components().collect()
  assert_eq(comps, [
    @path.RootDir(@path.PosixRoot),
    @path.Normal("a"),
    @path.CurDir,
    @path.Normal("b"),
    @path.ParentDir,
    @path.Normal("c"),
  ])

  let a = @path.FsPath::parse("/srv/app/a.mbt")
  let b = @path.FsPath::parse("/srv/app/b.mbt")
  assert_true(a < b)
  let table : Map[@path.FsPath, Int32] = Map([])
  table[a] = 1
  table[b] = 2
  assert_eq(table.get(a), Some(1))
  assert_eq(table.get(b), Some(2))

  let json_val = @json.ToJson::to_json(p)
  let decoded : @path.FsPath = @json.from_json(json_val)
  assert_eq(decoded, p)

  assert_eq(
    a.common_prefix(b).map(fn(x) { x.to_posix_string() }),
    Some("/srv/app"),
  )
  assert_true(a.common_prefix(@path.FsPath::parse("rel/a.mbt")) is None)
  assert_eq(
    a
    .strip_prefix(@path.FsPath::parse("/srv"))
    .map(fn(x) { x.to_posix_string() }),
    Some("app/a.mbt"),
  )
  assert_true(a.strip_prefix(@path.FsPath::parse("/sr")) is None)
  assert_eq(@path.strip_prefix("/srv/app/a.mbt", "/srv/app"), Some("a.mbt"))
  assert_eq(@path.strip_prefix("/srv/app2/a.mbt", "/srv/app"), None)
  assert_eq(@path.normalize_slashes("a\\\\b//c\\d/"), "a/b/c/d/")
  assert_eq(@path.normalize_slashes("///x//y"), "/x/y")
}

///|
test "Jail typestate witness, JailOptions Merge, NFC normalization, and depth/byte caps" {
  let base_opts = @path.JailOptions::resolve(max_depth=64)
  let merged = @path.JailOptions::resolve(
    config=base_opts,
    unicode_nfc=true,
    max_segment_bytes=32,
  )
  assert_eq(merged.max_depth, 64)
  assert_eq(merged.unicode_nfc, true)
  assert_eq(merged.max_segment_bytes, 32)
  assert_eq(merged.portable_windows_guard, true)

  let flipped = @path.JailOptions::resolve(
    config=base_opts,
    max_depth=16,
    wins=@moonknob.Wins::Base,
  )
  assert_eq(flipped.max_depth, 64)

  let jail = @path.Jail::new("/srv/uploads", options=merged)
  let nfd = jail.resolve("docs/cafe\u{0301}.txt")
  let nfc = jail.resolve("docs/caf\u{00E9}.txt")
  assert_eq(nfd.rel_path(), nfc.rel_path())
  assert_eq(nfd.to_posix_string(), "/srv/uploads/docs/caf\u{00E9}.txt")

  // NFD decomposed suffix on reserved Windows device name is still rejected.
  let nfd_con_refused = try {
    let _ = jail.resolve("CON.e\u{0301}")
    false
  } catch {
    @path.InvalidPath(_) => true
    _ => false
  }
  assert_true(nfd_con_refused)

  // Deeply nested 512-level path trips max_depth ceiling.
  let sb = StringBuilder()
  for i in 0..<512 {
    if i > 0 {
      sb.write_char('/')
    }
    sb.write_char('a')
  }
  let deep_refused = try {
    let _ = @path.Jail::new("/srv").resolve(sb.to_string())
    false
  } catch {
    @path.InvalidPath(_) => true
    _ => false
  }
  assert_true(deep_refused)

  // Segment exceeding max_segment_bytes is refused.
  let long_seg_refused = try {
    let _ = jail.resolve("0123456789012345678901234567890123")
    false
  } catch {
    @path.InvalidPath(_) => true
    _ => false
  }
  assert_true(long_seg_refused)

  // Path exceeding max_path_bytes is refused.
  let tiny_jail = @path.Jail::new(
    "/srv",
    options=@path.JailOptions::resolve(max_path_bytes=10),
  )
  let long_path_refused = try {
    let _ = tiny_jail.resolve("alpha/beta/gamma")
    false
  } catch {
    @path.InvalidPath(_) => true
    _ => false
  }
  assert_true(long_path_refused)
}

///|
test "Hardened jail_resolve and is_safe_archive_entry block Zip-Slip, device namespaces, ADS, and superscripts" {
  let attacks = [
    "", ".", "./", "/", "../secret", "a/../../secret", "/etc/passwd", "C:\\Windows\\win.ini",
    "C:/Windows/win.ini", "\\\\server\\share\\file", "\\\\?\\C:\\file.txt", "\\\\.\\COM1",
    "//?/C:/file.txt", "//./NUL", "CON", "CON.txt", "CON .txt", "NUL.log", "PRN",
    "AUX.bin", "COM1", "COM9.dat", "LPT1", "LPT9.log", "COM\u{00B9}", "COM\u{00B9}.txt",
    "COM\u{00B2}", "LPT\u{00B2}.log", "LPT\u{00B3}", "file.txt:$DATA", "a:b", "a\u{0}b",
    "trailing ", "trailing.", "a\\..\\..\\evil",
  ]
  for payload in attacks {
    assert_false(@path.is_safe_archive_entry(payload))
    if payload != "" && payload != "." && payload != "./" {
      let refused = try {
        let _ = @path.jail_resolve("/srv/repo", payload)
        false
      } catch {
        @path.NullByte(_) | @path.SandboxEscape(_) | @path.InvalidPath(_) =>
          true
      }
      assert_true(refused)
    }
  }
  for
    safe in [
      "src/main.mbt", "docs/guide.html", ".gitignore", "pkg/sub/a.tar.gz", "dir/",
    ] {
    assert_true(@path.is_safe_archive_entry(safe))
  }
  // Disabling portable_windows_guard on Posix permits Posix-only colons while still blocking escapes.
  let posix_only = @path.Jail::new(
    "/srv",
    options=@path.JailOptions::resolve(portable_windows_guard=false),
  )
  assert_eq(
    posix_only.resolve("logs/2026:01:01.log").to_posix_string(),
    "/srv/logs/2026:01:01.log",
  )
}
