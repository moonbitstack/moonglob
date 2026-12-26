// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Structured column-span compile diagnostic derived from a `Refused` error.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) struct Diagnostic {
  start : Int32 // 0-based inclusive start column in the glob pattern.
  stop : Int32 // 0-based exclusive end column in the glob pattern.
  message : String // Human-readable compile failure explanation.
}

///|
pub impl Show for Diagnostic with fn output(self, logger) {
  logger.write_string(
    "col \{self.start + 1}..\{self.stop + 1}: \{self.message}",
  )
}

///|
/// Render a caret-annotated diagnostic snippet pointing at `[start, stop)` in `pattern`.
pub fn Diagnostic::render(self : Diagnostic, pattern : StringView) -> String {
  let sb = StringBuilder()
  sb.write_string("error at col \{self.start + 1}..\{self.stop + 1}: ")
  sb.write_string(self.message)
  sb.write_string("\n  ")
  sb.write_string(pattern.to_owned())
  sb.write_string("\n  ")
  let width = if self.stop > self.start { self.stop - self.start } else { 1 }
  for _ in 0..<self.start {
    sb.write_char(' ')
  }
  for _ in 0..<width {
    sb.write_char('^')
  }
  sb.to_string()
}

///|
fn find_substr(haystack : StringView, needle : String) -> Int32? {
  let hlen = haystack.length()
  let nlen = needle.length()
  if nlen == 0 || nlen > hlen {
    return None
  }
  for i in 0..<(hlen - nlen + 1) {
    let mut ok = true
    for j in 0..<nlen {
      if haystack[i + j] != needle[j] {
        ok = false
        break
      }
    }
    if ok {
      return Some(i)
    }
  }
  None
}

///|
/// Convert a `Refused` compilation error into a column-span `Diagnostic` for `pattern`.
pub fn Refused::diagnostic(self : Refused, pattern : StringView) -> Diagnostic {
  let len = pattern.length()
  match self {
    UnclosedClass(idx) =>
      {
        start: idx,
        stop: if idx + 1 <= len {
          idx + 1
        } else {
          len
        },
        message: "unclosed character class '['",
      }
    UnclosedAlternation(idx) =>
      {
        start: idx,
        stop: if idx + 1 <= len {
          idx + 1
        } else {
          len
        },
        message: "unclosed brace alternation '{'",
      }
    InvalidRange(rng) =>
      match find_substr(pattern, rng) {
        Some(idx) =>
          {
            start: idx,
            stop: idx + rng.length(),
            message: "inverted character range '\{rng}'",
          }
        None =>
          { start: 0, stop: len, message: "inverted character range '\{rng}'", }
      }
    EmptyPattern =>
      { start: 0, stop: 0, message: "glob pattern cannot be empty", }
    InvalidRegex(msg) => { start: 0, stop: len, message: msg, }
    Exceeded(limit~, got~) =>
      {
        start: 0,
        stop: len,
        message: "brace expansion produced \{got} branches, exceeding max_alternations=\{limit}",
      }
  }
}

///|
/// Return `true` when `text` contains any unescaped glob metacharacter (`*`, `?`, `[`, `{`).
pub fn has_glob_meta(text : StringView) -> Bool {
  let chars = text.to_owned().to_array()
  let len = chars.length()
  let mut i = 0
  while i < len {
    let ch = chars[i]
    if ch == '\\' && i + 1 < len {
      i = i + 2
      continue
    }
    if ch == '*' || ch == '?' || ch == '[' || ch == '{' {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn unescape_static_seg(seg : String) -> String {
  let chars = seg.to_array()
  let len = chars.length()
  let out = StringBuilder()
  let mut i = 0
  while i < len {
    if chars[i] == '\\' && i + 1 < len {
      out.write_char(chars[i + 1])
      i = i + 2
    } else {
      out.write_char(chars[i])
      i = i + 1
    }
  }
  out.to_string()
}

///|
/// Split `self` into its deepest invariant static directory prefix and the remaining `Glob`.
pub fn Glob::partition(self : Glob) -> (@path.FsPath, Glob) {
  let dot_path = @path.FsPath::parse(".").normalize() catch {
    _ => abort("unreachable")
  }
  if !self.opts.literal_separator || self.opts.case_insensitive {
    return (dot_path, self)
  }
  match self.kind {
    Single(_) => ()
    _ => return (dot_path, self)
  }
  let segs = split_top_segments(self.raw)
  let leading_slash = segs.length() > 1 && segs[0] == ""
  let start_idx = if leading_slash { 1 } else { 0 }
  let static_segs : Array[String] = []
  let mut split_at = start_idx
  while split_at + 1 < segs.length() {
    let seg = segs[split_at]
    if seg == "" || seg == "." || seg == ".." || has_glob_meta(seg) {
      break
    }
    static_segs.push(unescape_static_seg(seg))
    split_at = split_at + 1
  }
  if static_segs.length() == 0 && !leading_slash {
    return (dot_path, self)
  }
  let prefix_sb = StringBuilder()
  if leading_slash {
    prefix_sb.write_char('/')
  }
  for idx, s in static_segs {
    if idx > 0 {
      prefix_sb.write_char('/')
    }
    prefix_sb.write_string(s)
  }
  let rem_sb = StringBuilder()
  for idx in split_at..<segs.length() {
    if idx > split_at {
      rem_sb.write_char('/')
    }
    rem_sb.write_string(segs[idx])
  }
  let rem_pat = rem_sb.to_string()
  if rem_pat == "" {
    return (dot_path, self)
  }
  let base_path = @path.FsPath::parse(prefix_sb.to_string()) catch {
    _ => return (dot_path, self)
  }
  let rem_glob = Glob::compile(rem_pat, options=self.opts) catch {
    _ => return (dot_path, self)
  }
  (base_path, rem_glob)
}

///|
/// Boolean OR combinator matching a path if any glob in `globs` matches.
pub fn Glob::any(globs : ArrayView[Glob]) -> Glob {
  let items = globs.to_owned()
  let raw_sb = StringBuilder()
  raw_sb.write_string("any(")
  for i, g in items {
    if i > 0 {
      raw_sb.write_string(", ")
    }
    raw_sb.write_string(g.raw)
  }
  raw_sb.write_char(')')
  let opts = if items.length() > 0 { items[0].opts } else { options }
  { raw: raw_sb.to_string(), regex_src: "", opts, kind: Any(items), }
}

///|
/// Boolean AND combinator matching a path only if every glob in `globs` matches.
pub fn Glob::all(globs : ArrayView[Glob]) -> Glob {
  let items = globs.to_owned()
  let raw_sb = StringBuilder()
  raw_sb.write_string("all(")
  for i, g in items {
    if i > 0 {
      raw_sb.write_string(", ")
    }
    raw_sb.write_string(g.raw)
  }
  raw_sb.write_char(')')
  let opts = if items.length() > 0 { items[0].opts } else { options }
  { raw: raw_sb.to_string(), regex_src: "", opts, kind: All(items), }
}

///|
/// Boolean NOT combinator matching a path if and only if `self` does not match.
pub fn Glob::not_(self : Glob) -> Glob {
  { raw: "not(\{self.raw})", regex_src: "", opts: self.opts, kind: Not(self), }
}
