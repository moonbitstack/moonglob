// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "empty, dotted, and anchored path folding" {
  assert_eq(@path.normalize_path(""), ".")
  assert_eq(@path.normalize_path("/"), "/")
  assert_eq(@path.normalize_path("////"), "/")
  assert_eq(@path.normalize_path("./a"), "a")
  assert_eq(@path.normalize_path("a/.."), ".")
  assert_eq(@path.normalize_path("/a/b/.."), "/a")
  assert_eq(@path.normalize_path("/a/b/./"), "/a/b/")
  assert_eq(@path.normalize_path("a//b///"), "a/b/")

  let root = @path.FsPath::parse("/")
  assert_true(root.is_abs())
  assert_eq(root.segments().length(), 0)
  assert_true(root.parent() is None)
  assert_eq(root.basename(), "")
  assert_eq(root.to_posix_string(), "/")

  let dotted = @path.FsPath::parse("./").normalize()
  assert_eq(dotted.to_posix_string(), ".")
  assert_true(dotted.parent() is None)
}

///|
test "stem, ext, and trailing separator edges" {
  assert_eq(@path.FsPath::parse("archive.tar.gz").stem(), "archive.tar")
  assert_eq(@path.FsPath::parse("archive.tar.gz").ext(), "gz")
  assert_eq(@path.FsPath::parse("foo.").stem(), "foo")
  assert_eq(@path.FsPath::parse("foo.").ext(), "")
  assert_eq(@path.FsPath::parse("file").stem(), "file")
  assert_eq(@path.FsPath::parse("file").ext(), "")
  assert_eq(@path.FsPath::parse(".profile").stem(), ".profile")
  assert_eq(@path.FsPath::parse(".profile").ext(), "")
  assert_true(@path.FsPath::parse("/a/b/").has_trailing_sep())
  assert_false(@path.FsPath::parse("/a/b").has_trailing_sep())
}

///|
test "join, relative diff, and refusal edges" {
  assert_eq(@path.join_path("/srv/app", "/etc/passwd"), "/etc/passwd")
  assert_eq(@path.join_path("a", "b/"), "a/b/")
  assert_eq(@path.join_path("/srv", "../x"), "/x")

  let same = @path.FsPath::parse("/srv/app")
  assert_eq(same.relative_to(same).to_posix_string(), ".")
  assert_eq(
    @path.FsPath::parse("/a/b").parent().unwrap().to_posix_string(),
    "/a",
  )

  let cross_roots = try {
    let _ = @path.FsPath::parse("/a").relative_to(@path.FsPath::parse("b"))
    false
  } catch {
    @path.InvalidPath(_) => true
    _e => false
  }
  assert_true(cross_roots)

  let cross_flavors = try {
    let _ = @path.FsPath::parse("/a").relative_to(
      @path.FsPath::parse("C:\\a", flavor=@path.Windows),
    )
    false
  } catch {
    @path.InvalidPath(_) => true
    _e => false
  }
  assert_true(cross_flavors)

  let dotdot_base = try {
    let _ = @path.FsPath::parse("a").relative_to(@path.FsPath::parse("../b"))
    false
  } catch {
    @path.InvalidPath(_) => true
    _e => false
  }
  assert_true(dotdot_base)
}

///|
test "Windows drive, extended prefix, UNC, and invalid forms" {
  let lower = @path.FsPath::parse("d:/x/y", flavor=@path.Windows)
  assert_eq(lower.root(), @path.Drive('D'))
  assert_eq(lower.normalize().to_native_string(), "D:\\x\\y")

  let extended = @path.FsPath::parse(
    "\\\\?\\C:\\dir\\file.txt",
    flavor=@path.Windows,
  )
  assert_eq(extended.root(), @path.Drive('C'))
  assert_eq(extended.normalize().to_native_string(), "C:\\dir\\file.txt")

  let unc = @path.FsPath::parse("\\\\server\\share\\a\\b", flavor=@path.Windows)
  assert_eq(unc.root(), @path.Unc(server="server", share="share"))
  assert_eq(unc.normalize().to_posix_string(), "//server/share/a/b")

  let drive_relative = try {
    let _ = @path.FsPath::parse("C:relative.txt", flavor=@path.Windows)
    false
  } catch {
    @path.InvalidPath(_) => true
    _e => false
  }
  assert_true(drive_relative)

  let bad_drive = try {
    let _ = @path.FsPath::parse("1:/x", flavor=@path.Windows)
    false
  } catch {
    @path.InvalidPath(_) => true
    _e => false
  }
  assert_true(bad_drive)

  let bad_unc = try {
    let _ = @path.FsPath::parse("\\\\server\\", flavor=@path.Windows)
    false
  } catch {
    @path.InvalidPath(_) => true
    _e => false
  }
  assert_true(bad_unc)
}

///|
test "NUL bytes report their exact code-unit index" {
  let idx = try {
    let _ = @path.normalize_path("x\u{0}y")
    -1
  } catch {
    @path.NullByte(i) => i
    _e => -2
  }
  assert_eq(idx, 1)

  let jail_idx = try {
    let _ = @path.jail_resolve("/srv", "ab\u{0}cd")
    -1
  } catch {
    @path.NullByte(i) => i
    _e => -2
  }
  assert_eq(jail_idx, 2)

  let early = try {
    let _ = @path.normalize_path("\u{0}")
    -1
  } catch {
    @path.NullByte(i) => i
    _e => -2
  }
  assert_eq(early, 0)
}

///|
test "jail_resolve admits legal round trips and rejects stepwise escapes" {
  assert_eq(@path.jail_resolve("/srv", "a/../b/../c"), "/srv/c")
  assert_eq(@path.jail_resolve("/srv/repo", "."), "/srv/repo")
  assert_eq(@path.jail_resolve("/srv/./repo/", "x/./y/../z"), "/srv/repo/x/z")

  let refusal = try {
    let _ = @path.jail_resolve("/srv", "safe/../../escape")
    "admitted"
  } catch {
    @path.SandboxEscape(_) => "escape"
    _e => "other"
  }
  assert_eq(refusal, "escape")

  let win = @path.jail_resolve(
    "C:\\srv\\repo",
    "assets\\..\\img\\logo.png",
    flavor=@path.Windows,
  )
  assert_eq(win, "C:\\srv\\repo\\img\\logo.png")

  let win_escape = try {
    let _ = @path.jail_resolve(
      "C:\\srv\\repo",
      "..\\..\\windows",
      flavor=@path.Windows,
    )
    "admitted"
  } catch {
    @path.SandboxEscape(_) => "escape"
    _e => "other"
  }
  assert_eq(win_escape, "escape")
}

///|
test "jail_resolve rejects Windows device names and malformed segments" {
  for
    bad in [
      "foo ", "bar.", "COM1.txt", "lpt9.log", "aux", "a:b", "wild*card", "a\u{1}b",
    ] {
    let result = try {
      let _ = @path.jail_resolve("C:\\jail", bad, flavor=@path.Windows)
      "admitted"
    } catch {
      @path.InvalidPath(_) => "invalid"
      @path.NullByte(_) => "nul"
      @path.SandboxEscape(_) => "escape"
    }
    assert_eq(result, "invalid")
  }

  // A dot in an ordinary name is still a valid Windows segment.
  assert_eq(
    @path.jail_resolve("C:\\jail", "notes/read.me", flavor=@path.Windows),
    "C:\\jail\\notes\\read.me",
  )
}
