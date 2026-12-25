// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Path syntax and root rules to interpret.
#derive(Eq, Debug)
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
#derive(Eq, Debug)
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
#derive(Eq, Debug)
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
/// Lexically collapse `.` and `..` segments while clamping anchored roots.
pub fn FsPath::normalize(self : FsPath) -> FsPath {
  let out : Array[String] = []
  let anchored = self.root_val != None
  for seg in self.segs {
    if seg == "" || seg == "." {
      continue
    }
    if seg == ".." {
      if out.length() > 0 && out[out.length() - 1] != ".." {
        let _ = out.pop()
      } else if !anchored {
        out.push("..")
      }
    } else {
      out.push(seg)
    }
  }
  {
    flavor_val: self.flavor_val,
    root_val: self.root_val,
    segs: out,
    trailing_sep: self.trailing_sep && out.length() > 0,
  }
}

///|
/// Join `other` onto `self`; an anchored `other` replaces `self`.
pub fn FsPath::join(self : FsPath, other : FsPath) -> FsPath {
  if other.root_val != None {
    return {
      flavor_val: self.flavor_val,
      root_val: other.root_val,
      segs: other.segs.copy(),
      trailing_sep: other.trailing_sep,
    }
  }
  let combined = self.segs.copy()
  for seg in other.segs {
    combined.push(seg)
  }
  {
    flavor_val: self.flavor_val,
    root_val: self.root_val,
    segs: combined,
    trailing_sep: if other.segs.length() > 0 {
      other.trailing_sep
    } else {
      self.trailing_sep || other.trailing_sep
    },
  }
}

///|
/// Compute a relative path leading from normalized `base` to normalized `self`.
pub fn FsPath::relative_to(
  self : FsPath,
  base : FsPath,
) -> FsPath raise Refused {
  if self.flavor_val != base.flavor_val {
    raise InvalidPath("cannot diff paths with different flavors")
  }
  let target = self.normalize()
  let origin = base.normalize()
  if target.root_val != origin.root_val {
    raise InvalidPath("cannot express path relative to a different root")
  }
  let mut common = 0
  let max_common = if target.segs.length() < origin.segs.length() {
    target.segs.length()
  } else {
    origin.segs.length()
  }
  while common < max_common && target.segs[common] == origin.segs[common] {
    common = common + 1
  }
  let rel : Array[String] = []
  for i in common..<origin.segs.length() {
    if origin.segs[i] == ".." {
      raise InvalidPath("cannot invert unanchored '..' in base path")
    }
    rel.push("..")
  }
  for i in common..<target.segs.length() {
    rel.push(target.segs[i])
  }
  {
    flavor_val: self.flavor_val,
    root_val: None,
    segs: rel,
    trailing_sep: false,
  }
}

///|
/// Return the parent directory if one exists above the current root.
pub fn FsPath::parent(self : FsPath) -> FsPath? {
  let norm = self.normalize()
  if norm.segs.length() == 0 {
    return None
  }
  let parent_segs = norm.segs[0:norm.segs.length() - 1].to_owned()
  Some({
    flavor_val: norm.flavor_val,
    root_val: norm.root_val,
    segs: parent_segs,
    trailing_sep: false,
  })
}

///|
/// Final path component, or empty string for a bare root.
pub fn FsPath::basename(self : FsPath) -> String {
  if self.segs.length() == 0 {
    ""
  } else {
    self.segs[self.segs.length() - 1]
  }
}

///|
/// Final path component (`std::path::Path::file_name` / `camino` alias of `basename`).
pub fn FsPath::file_name(self : FsPath) -> String {
  self.basename()
}

///|
/// Return a copy of `self` with its final segment's extension replaced by `ext`
/// (stripping any leading `.`, or removing the extension when `ext` is empty).
/// Preserves leading dots on hidden files like `.gitignore`.
pub fn FsPath::with_ext(
  self : FsPath,
  ext : StringView,
) -> FsPath raise Refused {
  check_no_nul(ext)
  if self.segs.length() == 0 {
    raise InvalidPath("cannot set extension on bare root path")
  }
  let raw_ext = ext.to_owned()
  let clean_ext = if raw_ext.has_prefix(".") {
    raw_ext[1:raw_ext.length()].to_owned()
  } else {
    raw_ext
  }
  for ch in clean_ext {
    if is_sep(ch, self.flavor_val) {
      raise InvalidPath("extension cannot contain path separator")
    }
  }
  let name = self.basename()
  if name == "." || name == ".." {
    raise InvalidPath("cannot set extension on relative traversal segment")
  }
  let base_stem = self.stem()
  let updated = if clean_ext == "" {
    base_stem
  } else {
    base_stem + "." + clean_ext
  }
  let next_segs = self.segs.copy()
  next_segs[next_segs.length() - 1] = updated
  {
    flavor_val: self.flavor_val,
    root_val: self.root_val,
    segs: next_segs,
    trailing_sep: false,
  }
}

///|
/// Return a copy of `self` with its final path component replaced by `name`.
pub fn FsPath::with_file_name(
  self : FsPath,
  name : StringView,
) -> FsPath raise Refused {
  check_no_nul(name)
  let s = name.to_owned()
  if s == "" || s == "." || s == ".." {
    raise InvalidPath("invalid file name: \{s}")
  }
  for ch in s {
    if is_sep(ch, self.flavor_val) {
      raise InvalidPath("file name cannot contain path separator")
    }
  }
  if self.flavor_val == Windows {
    validate_windows_segment(s)
  }
  if self.segs.length() == 0 {
    raise InvalidPath("cannot replace file name on bare root path")
  }
  let next_segs = self.segs.copy()
  next_segs[next_segs.length() - 1] = s
  {
    flavor_val: self.flavor_val,
    root_val: self.root_val,
    segs: next_segs,
    trailing_sep: false,
  }
}

///|
/// Structural segment-wise prefix check (`self` begins with normalized `base`).
pub fn FsPath::starts_with(self : FsPath, base : FsPath) -> Bool {
  let a = self.normalize()
  let b = base.normalize()
  if a.flavor_val != b.flavor_val || a.root_val != b.root_val {
    return false
  }
  if b.segs.length() > a.segs.length() {
    return false
  }
  for i in 0..<b.segs.length() {
    if a.segs[i] != b.segs[i] {
      return false
    }
  }
  true
}

///|
/// Structural segment-wise suffix check (`self` ends with normalized `child`).
pub fn FsPath::ends_with(self : FsPath, child : FsPath) -> Bool {
  let a = self.normalize()
  let b = child.normalize()
  if a.flavor_val != b.flavor_val {
    return false
  }
  if b.root_val != None {
    return a.root_val == b.root_val && a.segs == b.segs
  }
  if b.segs.length() > a.segs.length() {
    return false
  }
  let offset = a.segs.length() - b.segs.length()
  for i in 0..<b.segs.length() {
    if a.segs[offset + i] != b.segs[i] {
      return false
    }
  }
  true
}

///|
fn last_dot_in_basename(name : String) -> Int32? {
  let len = name.length()
  let mut found : Int32? = None
  for i in 1..<len {
    if name[i] == '.' {
      found = Some(i)
    }
  }
  found
}

///|
/// Basename without its final extension (leading dot on hidden files stays intact).
pub fn FsPath::stem(self : FsPath) -> String {
  let name = self.basename()
  if name == "" || name == "." || name == ".." {
    return name
  }
  match last_dot_in_basename(name) {
    Some(idx) => name[0:idx].to_owned()
    None => name
  }
}

///|
/// Final extension excluding the leading `.`, or empty string when none exists.
pub fn FsPath::ext(self : FsPath) -> String {
  let name = self.basename()
  if name == "" || name == "." || name == ".." {
    return ""
  }
  match last_dot_in_basename(name) {
    Some(idx) =>
      if idx + 1 < name.length() {
        name[idx + 1:name.length()].to_owned()
      } else {
        ""
      }
    None => ""
  }
}

///|
/// Whether the path has an anchored root (`PosixRoot`, `Drive`, or `Unc`).
pub fn FsPath::is_abs(self : FsPath) -> Bool {
  self.root_val != None
}

///|
/// Whether the original input terminated with a separator after segments.
pub fn FsPath::has_trailing_sep(self : FsPath) -> Bool {
  self.trailing_sep
}

///|
/// Immutable view of path segments.
pub fn FsPath::segments(self : FsPath) -> ArrayView[String] {
  self.segs[:]
}

///|
/// Path root kind.
pub fn FsPath::root(self : FsPath) -> Root {
  self.root_val
}

///|
/// Path flavor.
pub fn FsPath::flavor(self : FsPath) -> Flavor {
  self.flavor_val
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
/// Normalize a raw path string lexically under `flavor`.
pub fn normalize_path(
  raw : StringView,
  flavor~ : Flavor = Posix,
) -> String raise Refused {
  FsPath::parse(raw, flavor~).normalize().to_native_string()
}

///|
/// Join `base` and `child` and normalize the resulting path.
pub fn join_path(
  base : StringView,
  child : StringView,
  flavor~ : Flavor = Posix,
) -> String raise Refused {
  let b = FsPath::parse(base, flavor~)
  let c = FsPath::parse(child, flavor~)
  b.join(c).normalize().to_native_string()
}

///|
fn upper_ascii(s : String) -> String {
  let out = StringBuilder()
  for ch in s {
    out.write_char(to_ascii_upper(ch))
  }
  out.to_string()
}

///|
fn is_windows_reserved_name(seg : String) -> Bool {
  let len = seg.length()
  let mut end = len
  for i in 0..<len {
    if seg[i] == '.' {
      end = i
      break
    }
  }
  let stem = upper_ascii(seg[0:end].to_owned())
  match stem {
    "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$" => true
    _ =>
      if (stem.has_prefix("COM") || stem.has_prefix("LPT")) &&
        stem.length() == 4 {
        let d = stem[3]
        d >= '1' && d <= '9'
      } else {
        false
      }
  }
}

///|
fn validate_windows_segment(seg : String) -> Unit raise Refused {
  if seg == "" || seg == "." || seg == ".." {
    return
  }
  for ch in seg {
    if ch == ':' ||
      ch == '<' ||
      ch == '>' ||
      ch == '"' ||
      ch == '|' ||
      ch == '?' ||
      ch == '*' {
      raise InvalidPath("illegal character in Windows path segment: \{seg}")
    }
    if ch.to_int() < 32 {
      raise InvalidPath("control character in Windows path segment: \{seg}")
    }
  }
  let last = seg[seg.length() - 1]
  if last == ' ' || last == '.' {
    raise InvalidPath("Windows segment cannot end with space or dot: \{seg}")
  }
  if is_windows_reserved_name(seg) {
    raise InvalidPath("reserved Windows device name: \{seg}")
  }
}

///|
/// Safely resolve `untrusted` inside `root` without allowing escape above the jail root,
/// absolute override, NUL bytes, or Windows reserved device names.
pub fn jail_resolve(
  root : StringView,
  untrusted : StringView,
  flavor~ : Flavor = Posix,
) -> String raise Refused {
  let jail = FsPath::parse(root, flavor~).normalize()
  let rel = FsPath::parse(untrusted, flavor~)
  if rel.root_val != None {
    raise SandboxEscape("absolute path cannot enter sandbox")
  }
  // Check relative stack depth at every step so intermediate `..` cannot step outside
  // the jail root even if later segments re-enter (guards symlinked directory traversals).
  let rel_stack : Array[String] = []
  for seg in rel.segs {
    if seg == "" || seg == "." {
      continue
    }
    if seg == ".." {
      if rel_stack.length() == 0 {
        raise SandboxEscape("path escapes sandbox root via '..'")
      }
      let _ = rel_stack.pop()
    } else {
      if flavor == Windows {
        validate_windows_segment(seg)
      }
      rel_stack.push(seg)
    }
  }
  let out = jail.segs.copy()
  for seg in rel_stack {
    out.push(seg)
  }
  let resolved : FsPath = {
    flavor_val: flavor,
    root_val: jail.root_val,
    segs: out,
    trailing_sep: false,
  }
  resolved.to_native_string()
}
