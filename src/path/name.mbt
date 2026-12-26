// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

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
fn upper_ascii(s : String) -> String {
  let out = StringBuilder()
  for ch in s {
    out.write_char(to_ascii_upper(ch))
  }
  out.to_string()
}

///|
fn utf8_byte_len(s : String) -> Int32 {
  let mut total : Int32 = 0
  for ch in s {
    let cp = ch.to_int()
    if cp < 0x80 {
      total = total + 1
    } else if cp < 0x800 {
      total = total + 2
    } else if cp < 0x10000 {
      total = total + 3
    } else {
      total = total + 4
    }
  }
  total
}

///|
fn is_device_suffix(ch : Char) -> Bool {
  (ch >= '0' && ch <= '9') ||
  ch == '\u{00B9}' ||
  ch == '\u{00B2}' ||
  ch == '\u{00B3}'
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
  while end > 0 && seg[end - 1] == ' ' {
    end = end - 1
  }
  let stem = upper_ascii(seg[0:end].to_owned())
  match stem {
    "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$" => true
    _ => {
      let chars = stem.to_array()
      if chars.length() == 4 &&
        (
          (chars[0] == 'C' && chars[1] == 'O' && chars[2] == 'M') ||
          (chars[0] == 'L' && chars[1] == 'P' && chars[2] == 'T')
        ) {
        is_device_suffix(chars[3])
      } else {
        false
      }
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
