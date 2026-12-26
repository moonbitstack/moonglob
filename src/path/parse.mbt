// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Path syntax and root rules to interpret.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) enum Flavor {
  Posix // POSIX slash-separated paths.
  Windows // Win32 drive, UNC, and slash/backslash paths.
}

///|
pub impl Show for Flavor with fn output(self, logger) {
  match self {
    Posix => logger.write_string("Posix")
    Windows => logger.write_string("Windows")
  }
}

///|
/// Parsed anchor of a path.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) enum Root {
  None // Relative path with no leading anchor.
  PosixRoot // Leading `/` (or drive-relative `\`).
  Drive(Char) // Windows drive root such as `C:\`.
  Unc(server~ : String, share~ : String) // Windows `\\server\share` root.
}

///|
pub impl Show for Root with fn output(self, logger) {
  match self {
    None => logger.write_string("None")
    PosixRoot => logger.write_string("PosixRoot")
    Drive(c) => logger.write_string("Drive('\{c}')")
    Unc(server~, share~) =>
      logger.write_string("Unc(server=\"\{server}\", share=\"\{share}\")")
  }
}

///|
/// Structural component yielded by `FsPath::components`.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) enum Component {
  RootDir(Root) // Anchored path root (`PosixRoot`, `Drive`, or `Unc`).
  CurDir // Current directory segment `.`.
  ParentDir // Parent directory segment `..`.
  Normal(String) // Ordinary path segment.
}

///|
pub impl Show for Component with fn output(self, logger) {
  match self {
    RootDir(r) => logger.write_string("RootDir(\{r})")
    CurDir => logger.write_string("CurDir")
    ParentDir => logger.write_string("ParentDir")
    Normal(s) => logger.write_string("Normal(\"\{s}\")")
  }
}

///|
/// Why a path operation was refused.
#derive(Eq, Debug)
pub(all) suberror Refused {
  NullByte(Int32) // A NUL byte (`\u{0}`) appeared in path input at the reported code-unit index.
  SandboxEscape(String) // Untrusted relative path attempted to escape or override the sandbox root.
  InvalidPath(String) // Path syntax or root semantics are invalid.
}

///|
pub impl Show for Refused with fn output(self, logger) {
  match self {
    NullByte(idx) => logger.write_string("NullByte(\{idx})")
    SandboxEscape(msg) => logger.write_string("SandboxEscape(\"\{msg}\")")
    InvalidPath(msg) => logger.write_string("InvalidPath(\"\{msg}\")")
  }
}

///|
/// Immutable parsed path value with structural normalization and formatting.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
struct FsPath {
  flavor_val : Flavor
  root_val : Root
  segs : Array[String]
  trailing_sep : Bool
}

///|
pub impl Show for FsPath with fn output(self, logger) {
  logger.write_string(self.to_native_string())
}

///|
fn is_sep(ch : Char, flavor : Flavor) -> Bool {
  match flavor {
    Posix => ch == '/'
    Windows => ch == '/' || ch == '\\'
  }
}

///|
fn is_ascii_alpha(ch : Char) -> Bool {
  (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')
}

///|
fn to_ascii_upper(ch : Char) -> Char {
  if ch >= 'a' && ch <= 'z' {
    (ch.to_int() - 32).unsafe_to_char()
  } else {
    ch
  }
}

///|
fn check_no_nul(raw : StringView) -> Unit raise Refused {
  let len = raw.length()
  for i in 0..<len {
    if raw[i].to_int() == 0 {
      raise NullByte(i)
    }
  }
}

///|
fn split_segments(rest : StringView, flavor : Flavor) -> (Array[String], Bool) {
  let segs : Array[String] = []
  let len = rest.length()
  let mut start = 0
  for i in 0..<len {
    let ch = rest[i].to_int().unsafe_to_char()
    if is_sep(ch, flavor) {
      if i > start {
        segs.push(rest[start:i].to_owned())
      }
      start = i + 1
    }
  }
  let mut trailing = false
  if start < len {
    segs.push(rest[start:len].to_owned())
  } else if len > 0 && segs.length() > 0 {
    trailing = true
  }
  (segs, trailing)
}

///|
fn parse_unc_rest(rest : StringView) -> (Root, StringView) raise Refused {
  let len = rest.length()
  let mut i = 0
  while i < len && is_sep(rest[i].to_int().unsafe_to_char(), Windows) {
    i = i + 1
  }
  let s_start = i
  while i < len && !is_sep(rest[i].to_int().unsafe_to_char(), Windows) {
    i = i + 1
  }
  if i == s_start {
    raise InvalidPath("UNC path missing server name")
  }
  let server = rest[s_start:i].to_owned()
  while i < len && is_sep(rest[i].to_int().unsafe_to_char(), Windows) {
    i = i + 1
  }
  let sh_start = i
  while i < len && !is_sep(rest[i].to_int().unsafe_to_char(), Windows) {
    i = i + 1
  }
  if i == sh_start {
    raise InvalidPath("UNC path missing share name")
  }
  let share = rest[sh_start:i].to_owned()
  (Unc(server~, share~), rest[i:len])
}

///|
/// Parse a string slice into a structural `FsPath` under `flavor`.
pub fn FsPath::parse(
  raw : StringView,
  flavor~ : Flavor = Posix,
) -> FsPath raise Refused {
  check_no_nul(raw)
  let len = raw.length()
  match flavor {
    Posix =>
      if len > 0 && raw[0] == '/' {
        let (segs, trailing) = split_segments(raw[1:len], Posix)
        {
          flavor_val: Posix,
          root_val: PosixRoot,
          segs,
          trailing_sep: trailing,
        }
      } else {
        let (segs, trailing) = split_segments(raw, Posix)
        { flavor_val: Posix, root_val: None, segs, trailing_sep: trailing, }
      }
    Windows => {
      if len >= 8 &&
        (raw[0] == '\\' || raw[0] == '/') &&
        (raw[1] == '\\' || raw[1] == '/') &&
        raw[2] == '?' &&
        (raw[3] == '\\' || raw[3] == '/') &&
        (raw[4] == 'U' || raw[4] == 'u') &&
        (raw[5] == 'N' || raw[5] == 'n') &&
        (raw[6] == 'C' || raw[6] == 'c') &&
        (raw[7] == '\\' || raw[7] == '/') {
        let (root_val, tail) = parse_unc_rest(raw[8:len])
        let (segs, trailing) = split_segments(tail, Windows)
        return { flavor_val: Windows, root_val, segs, trailing_sep: trailing, }
      }
      if len >= 4 &&
        (raw[0] == '\\' || raw[0] == '/') &&
        (raw[1] == '\\' || raw[1] == '/') &&
        raw[2] == '?' &&
        (raw[3] == '\\' || raw[3] == '/') {
        return FsPath::parse(raw[4:len], flavor=Windows)
      }
      if len >= 2 &&
        is_sep(raw[0].to_int().unsafe_to_char(), Windows) &&
        is_sep(raw[1].to_int().unsafe_to_char(), Windows) {
        let (root_val, tail) = parse_unc_rest(raw[2:len])
        let (segs, trailing) = split_segments(tail, Windows)
        return { flavor_val: Windows, root_val, segs, trailing_sep: trailing, }
      }
      if len >= 2 && raw[1] == ':' {
        let c = raw[0].to_int().unsafe_to_char()
        if !is_ascii_alpha(c) {
          raise InvalidPath("invalid Windows drive designator")
        }
        if len == 2 || !is_sep(raw[2].to_int().unsafe_to_char(), Windows) {
          raise InvalidPath("drive-relative path is unsupported")
        }
        let drive = to_ascii_upper(c)
        let (segs, trailing) = split_segments(raw[3:len], Windows)
        return {
          flavor_val: Windows,
          root_val: Drive(drive),
          segs,
          trailing_sep: trailing,
        }
      }
      if len >= 1 && is_sep(raw[0].to_int().unsafe_to_char(), Windows) {
        let (segs, trailing) = split_segments(raw[1:len], Windows)
        return {
          flavor_val: Windows,
          root_val: PosixRoot,
          segs,
          trailing_sep: trailing,
        }
      }
      let (segs, trailing) = split_segments(raw, Windows)
      { flavor_val: Windows, root_val: None, segs, trailing_sep: trailing, }
    }
  }
}

///|
fn format_path(p : FsPath, sep : String) -> String {
  let out = StringBuilder()
  match p.root_val {
    None => if p.segs.length() == 0 { return "." }
    PosixRoot => out.write_string(sep)
    Drive(c) => {
      out.write_char(c)
      out.write_string(":")
      out.write_string(sep)
    }
    Unc(server~, share~) => {
      out.write_string(sep)
      out.write_string(sep)
      out.write_string(server)
      out.write_string(sep)
      out.write_string(share)
      if p.segs.length() > 0 {
        out.write_string(sep)
      }
    }
  }
  for i, seg in p.segs {
    if i > 0 {
      out.write_string(sep)
    }
    out.write_string(seg)
  }
  if p.trailing_sep && p.segs.length() > 0 {
    out.write_string(sep)
  }
  out.to_string()
}

///|
/// Render the path using `/` separators regardless of flavor.
pub fn FsPath::to_posix_string(self : FsPath) -> String {
  format_path(self, "/")
}

///|
/// Render the path using native separators for its flavor (`\` on `Windows`, `/` on `Posix`).
pub fn FsPath::to_native_string(self : FsPath) -> String {
  match self.flavor_val {
    Posix => format_path(self, "/")
    Windows => format_path(self, "\\")
  }
}

///|
/// Replace backslashes with `/` and collapse repeated slashes into single `/`.
pub fn normalize_slashes(raw : StringView) -> String {
  let out = StringBuilder()
  let mut prev_slash = false
  for ch in raw {
    if ch == '/' || ch == '\\' {
      if !prev_slash {
        out.write_char('/')
        prev_slash = true
      }
    } else {
      out.write_char(ch)
      prev_slash = false
    }
  }
  out.to_string()
}
