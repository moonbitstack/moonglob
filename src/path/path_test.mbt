// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "POSIX normalization, join, and relative diff" {
  assert_eq(@path.normalize_path("/a/b/../c/./d//"), "/a/c/d/")
  assert_eq(@path.normalize_path("/../../x"), "/x")
  assert_eq(@path.normalize_path("a/b/../.."), ".")
  assert_eq(@path.normalize_path("../a/b/../c"), "../a/c")
  assert_eq(
    @path.join_path("/srv/app", "config/../data/db.sqlite"),
    "/srv/app/data/db.sqlite",
  )
  assert_eq(@path.join_path("/srv/app", "/etc/passwd"), "/etc/passwd")

  let target = @path.FsPath::parse("/var/log/app/app.log")
  let base = @path.FsPath::parse("/var/lib")
  assert_eq(target.relative_to(base).to_posix_string(), "../log/app/app.log")
  assert_eq(target.basename(), "app.log")
  assert_eq(target.stem(), "app")
  assert_eq(target.ext(), "log")
  let hidden = @path.FsPath::parse("/home/user/.bashrc")
  assert_eq(hidden.stem(), ".bashrc")
  assert_eq(hidden.ext(), "")
  assert_eq(hidden.parent().unwrap().to_posix_string(), "/home/user")
}

///|
test "Windows drive, UNC, and extended-length parsing" {
  let win = @path.FsPath::parse("c:/proj/sub/../src\\main.mbt", flavor=Windows).normalize()
  assert_eq(win.root(), @path.Drive('C'))
  assert_eq(win.to_native_string(), "C:\\proj\\src\\main.mbt")
  assert_eq(win.to_posix_string(), "C:/proj/src/main.mbt")

  let unc = @path.FsPath::parse(
    "\\\\?\\UNC\\fileserver\\share\\dir\\file.txt",
    flavor=Windows,
  )
  assert_eq(unc.root(), @path.Unc(server="fileserver", share="share"))
  assert_eq(unc.to_native_string(), "\\\\fileserver\\share\\dir\\file.txt")
  assert_true(unc.is_abs())

  try {
    let _ = @path.FsPath::parse("C:relative.txt", flavor=Windows)
    fail("expected InvalidPath for drive-relative path")
  } catch {
    @path.InvalidPath(_) => ()
    e => fail("unexpected: \{e}")
  }
}

///|
test "jail_resolve prevents escape, NUL byte, and Windows device names" {
  assert_eq(
    @path.jail_resolve("/srv/repo", "src/./lib/../main.mbt"),
    "/srv/repo/src/main.mbt",
  )
  assert_eq(
    @path.jail_resolve("C:\\srv\\repo", "assets\\logo.png", flavor=Windows),
    "C:\\srv\\repo\\assets\\logo.png",
  )

  for bad in ["../secret", "a/../../secret", "/etc/passwd", "a\u{0}b"] {
    try {
      let _ = @path.jail_resolve("/srv/repo", bad)
      fail("expected refusal for \{bad}")
    } catch {
      @path.SandboxEscape(_) | @path.NullByte(_) => ()
      e => fail("unexpected error: \{e}")
    }
  }

  for
    win_bad in [
      "CON", "nul.txt", "COM1", "lpt9.log", "foo ", "bar.", "a:stream",
    ] {
    try {
      let _ = @path.jail_resolve("C:\\jail", win_bad, flavor=Windows)
      fail("expected refusal for Windows path \{win_bad}")
    } catch {
      @path.InvalidPath(_) => ()
      e => fail("unexpected error for \{win_bad}: \{e}")
    }
  }
}

///|
test "FsPath file_name, with_ext, with_file_name, starts_with, ends_with" {
  let p = @path.FsPath::parse("/workspace/src/main.mbt")
  assert_eq(p.file_name(), "main.mbt")
  assert_eq(p.with_ext("wasm").to_posix_string(), "/workspace/src/main.wasm")
  assert_eq(p.with_ext(".js").to_posix_string(), "/workspace/src/main.js")
  assert_eq(p.with_ext("").to_posix_string(), "/workspace/src/main")
  assert_eq(
    p.with_file_name("lib.mbt").to_posix_string(),
    "/workspace/src/lib.mbt",
  )

  // Hidden dotfile preserves leading dot on stem/with_ext
  let dot = @path.FsPath::parse("/repo/.gitignore")
  assert_eq(dot.with_ext("bak").to_posix_string(), "/repo/.gitignore.bak")
  assert_eq(dot.with_ext("").to_posix_string(), "/repo/.gitignore")

  // Structural prefix and suffix checks
  assert_true(p.starts_with(@path.FsPath::parse("/workspace/src")))
  assert_false(p.starts_with(@path.FsPath::parse("/workspace/sr")))
  assert_true(p.ends_with(@path.FsPath::parse("src/main.mbt")))
  assert_false(p.ends_with(@path.FsPath::parse("other/main.mbt")))
}
