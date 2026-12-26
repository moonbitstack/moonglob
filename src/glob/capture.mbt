// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Wildcard capture groups extracted from a successful `Glob::captures` match.
#derive(Eq, Debug)
struct GlobCaptures {
  groups : Array[String]
}

///|
pub impl Show for GlobCaptures with fn output(self, logger) {
  logger.write_string("GlobCaptures(")
  for i, g in self.groups {
    if i > 0 {
      logger.write_string(", ")
    }
    logger.write_string("$\{i}=\"\{g}\"")
  }
  logger.write_string(")")
}

///|
/// Return capture group `index` (`0` is the full match; `1..n` are wildcard captures).
#alias("_[_]")
pub fn GlobCaptures::at(self : GlobCaptures, index : Int32) -> String {
  self.groups[index]
}

///|
/// Safely look up capture group `index`, returning `None` if out of bounds.
pub fn GlobCaptures::get(self : GlobCaptures, index : Int32) -> String? {
  if index < 0 || index >= self.groups.length() {
    None
  } else {
    Some(self.groups[index])
  }
}

///|
/// Total number of capture slots including slot `0` (the full matched path).
pub fn GlobCaptures::length(self : GlobCaptures) -> Int32 {
  self.groups.length()
}

///|
/// The full normalized candidate string matched by the glob (group `0`).
pub fn GlobCaptures::matched(self : GlobCaptures) -> String {
  if self.groups.length() == 0 {
    ""
  } else {
    self.groups[0]
  }
}

///|
/// Copy all capture strings (`groups[0..length]`) into an owned array.
pub fn GlobCaptures::to_array(self : GlobCaptures) -> Array[String] {
  self.groups.copy()
}

///|
/// Rewrite `template` by substituting `$0..$n`, `${n}`, and `$$` (literal `$`).
pub fn GlobCaptures::expand(
  self : GlobCaptures,
  template : StringView,
) -> String {
  let chars = template.to_owned().to_array()
  let len = chars.length()
  let out = StringBuilder()
  let mut i = 0
  while i < len {
    let ch = chars[i]
    if ch != '$' {
      out.write_char(ch)
      i = i + 1
      continue
    }
    if i + 1 >= len {
      out.write_char('$')
      break
    }
    let nxt = chars[i + 1]
    if nxt == '$' {
      out.write_char('$')
      i = i + 2
    } else if nxt == '{' {
      let mut j = i + 2
      let mut num : Int32 = 0
      let mut has_digit = false
      while j < len && chars[j] >= '0' && chars[j] <= '9' {
        num = num * 10 + (chars[j].to_int() - '0'.to_int())
        has_digit = true
        j = j + 1
      }
      if has_digit && j < len && chars[j] == '}' {
        match self.get(num) {
          Some(s) => out.write_string(s)
          None => ()
        }
        i = j + 1
      } else {
        out.write_char('$')
        i = i + 1
      }
    } else if nxt >= '0' && nxt <= '9' {
      let mut j = i + 1
      let mut num : Int32 = 0
      while j < len && chars[j] >= '0' && chars[j] <= '9' {
        num = num * 10 + (chars[j].to_int() - '0'.to_int())
        j = j + 1
      }
      match self.get(num) {
        Some(s) => out.write_string(s)
        None => ()
      }
      i = j
    } else {
      out.write_char('$')
      i = i + 1
    }
  }
  out.to_string()
}

///|
fn emit_capture_inline(
  chars : Array[Char],
  start : Int32,
  end : Int32,
  opts : Options,
  out : StringBuilder,
  capture_wildcards : Bool,
) -> Unit raise Refused {
  let any_ch = if opts.literal_separator { "[^/]" } else { "." }
  let star_ch = if opts.literal_separator { "[^/]*" } else { ".*" }
  let mut i = start
  while i < end {
    let ch = chars[i]
    if ch == '\\' && i + 1 < end {
      escape_regex_char(chars[i + 1], out)
      i = i + 2
    } else if ch == '*' {
      while i + 1 < end && chars[i + 1] == '*' {
        i = i + 1
      }
      if capture_wildcards {
        out.write_char('(')
        out.write_string(star_ch)
        out.write_char(')')
      } else {
        out.write_string(star_ch)
      }
      i = i + 1
    } else if ch == '?' {
      if capture_wildcards {
        out.write_char('(')
        out.write_string(any_ch)
        out.write_char(')')
      } else {
        out.write_string(any_ch)
      }
      i = i + 1
    } else if ch == '[' {
      let sub = chars[0:end].to_owned()
      let (tok, next_i) = parse_char_class(sub, i, {
        ..opts,
        case_insensitive: false,
      })
      if capture_wildcards {
        out.write_char('(')
      }
      match tok {
        Class(neg~, raw_items~) =>
          append_class_regex(neg, raw_items, opts.literal_separator, false, out)
        _ => ()
      }
      if capture_wildcards {
        out.write_char(')')
      }
      i = next_i
    } else if ch == '{' {
      let mut depth = 1
      let mut j = i + 1
      let splits : Array[Int32] = [i]
      while j < end && depth > 0 {
        let cj = chars[j]
        if cj == '\\' && j + 1 < end {
          j = j + 2
          continue
        }
        if cj == '[' {
          j = skip_class_end(chars, j) + 1
          continue
        }
        if cj == '{' {
          depth = depth + 1
        } else if cj == '}' {
          depth = depth - 1
          if depth == 0 {
            splits.push(j)
            break
          }
        } else if cj == ',' && depth == 1 {
          splits.push(j)
        }
        j = j + 1
      }
      if capture_wildcards {
        out.write_char('(')
      } else {
        out.write_string("(?:")
      }
      for s_idx in 0..<(splits.length() - 1) {
        if s_idx > 0 {
          out.write_char('|')
        }
        emit_capture_inline(
          chars,
          splits[s_idx] + 1,
          splits[s_idx + 1],
          opts,
          out,
          false,
        )
      }
      out.write_char(')')
      i = j + 1
    } else {
      escape_regex_char(ch, out)
      i = i + 1
    }
  }
}

///|
fn split_top_segments(pat : String) -> Array[String] {
  let chars = pat.to_array()
  let len = chars.length()
  let out : Array[String] = []
  let mut start = 0
  let mut brace_depth = 0
  let mut i = 0
  while i < len {
    let ch = chars[i]
    if ch == '\\' && i + 1 < len {
      i = i + 2
      continue
    }
    if ch == '[' {
      let end_cls = skip_class_end(chars, i) catch { _ => len - 1 }
      i = end_cls + 1
      continue
    }
    if ch == '{' {
      brace_depth = brace_depth + 1
    } else if ch == '}' && brace_depth > 0 {
      brace_depth = brace_depth - 1
    } else if ch == '/' && brace_depth == 0 {
      out.push(String::from_array(chars[start:i]))
      start = i + 1
    }
    i = i + 1
  }
  out.push(String::from_array(chars[start:len]))
  out
}

///|
fn lower_capture_regex(pat : String, opts : Options) -> String raise Refused {
  let out = StringBuilder()
  if !opts.literal_separator {
    let chars = pat.to_array()
    emit_capture_inline(chars, 0, chars.length(), opts, out, true)
    return out.to_string()
  }
  let segs = split_top_segments(pat)
  let clean : Array[String] = []
  for seg in segs {
    if seg == "**" && clean.length() > 0 && clean[clean.length() - 1] == "**" {
      continue
    }
    clean.push(seg)
  }
  let n = clean.length()
  let mut i = 0
  while i < n {
    let seg = clean[i]
    if seg == "**" {
      if n == 1 {
        out.write_string("((?:[^/]+(?:/[^/]+)*)?)")
      } else if i == n - 1 {
        out.write_string("/((?:[^/]+(?:/[^/]+)*)?)")
      } else if i == 0 || (i == 1 && clean[0] == "") {
        if i == 1 && clean[0] == "" {
          out.write_char('/')
        }
        out.write_string("(?:([^/]+(?:/[^/]+)*)/)?")
      } else {
        out.write_string("/(?:([^/]+(?:/[^/]+)*)/)?")
      }
      i = i + 1
      continue
    }
    if i > 0 && clean[i - 1] != "**" {
      out.write_char('/')
    }
    if !(seg == "" && (i == 0 || i == n - 1) && n > 1) {
      let chars = seg.to_array()
      emit_capture_inline(chars, 0, chars.length(), opts, out, true)
    }
    i = i + 1
  }
  out.to_string()
}

///|
/// Match `candidate` and extract each wildcard (`*`, `**`, `?`, `[...]`, `{a,b}`) into `GlobCaptures`.
pub fn Glob::captures(self : Glob, candidate : StringView) -> GlobCaptures? {
  if !self.matches(candidate) {
    return None
  }
  let norm = normalize_seps(candidate)
  match self.kind {
    Any(gs) => {
      for g in gs {
        match g.captures(candidate) {
          Some(c) => return Some(c)
          None => ()
        }
      }
      Some({ groups: [norm], })
    }
    All(_) | Not(_) => Some({ groups: [norm], })
    Single(_) => {
      let cap_src = lower_capture_regex(self.raw, self.opts) catch {
        _ => return Some({ groups: [norm], })
      }
      let flags = if self.opts.case_insensitive {
        { ..@moonregex.flags, ignorecase: true, fullcase: true, }
      } else {
        @moonregex.flags
      }
      let cap_re = @moonregex.compile(cap_src, flags~) catch {
        _ => return Some({ groups: [norm], })
      }
      let m_opt = cap_re.full(norm) catch { _ => None }
      match m_opt {
        Some(m) => {
          let groups : Array[String] = [m.content().to_owned()]
          for g_opt in m.groups() {
            match g_opt {
              Some(s) => groups.push(s)
              None => groups.push("")
            }
          }
          Some({ groups, })
        }
        None => Some({ groups: [norm], })
      }
    }
  }
}
