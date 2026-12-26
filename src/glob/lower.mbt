// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn tokenize_segment(
  seg : String,
  opts : Options,
) -> Array[SegTok] raise Refused {
  let chars = seg.to_array()
  let toks : Array[SegTok] = []
  let mut i = 0
  let len = chars.length()
  while i < len {
    let ch = chars[i]
    if ch == '\\' && i + 1 < len {
      let lit = chars[i + 1]
      if opts.case_insensitive {
        for fc in fold_char(lit, true) {
          toks.push(Lit(fc))
        }
      } else {
        toks.push(Lit(lit))
      }
      i = i + 2
    } else if ch == '*' {
      while i + 1 < len && chars[i + 1] == '*' {
        i = i + 1
      }
      toks.push(Star)
      i = i + 1
    } else if ch == '?' {
      toks.push(AnyChar)
      i = i + 1
    } else if ch == '[' {
      let (cls, next_i) = parse_char_class(chars, i, opts)
      toks.push(cls)
      i = next_i
    } else {
      if opts.case_insensitive {
        for fc in fold_char(ch, true) {
          toks.push(Lit(fc))
        }
      } else {
        toks.push(Lit(ch))
      }
      i = i + 1
    }
  }
  toks
}

///|
fn emit_tok(tok : SegTok, opts : Options, out : StringBuilder) -> Unit {
  let any_ch = if opts.literal_separator { "[^/]" } else { "." }
  let star_ch = if opts.literal_separator { "[^/]*" } else { ".*" }
  match tok {
    Lit(c) => escape_regex_char(c, out)
    Star => out.write_string(star_ch)
    AnyChar => out.write_string(any_ch)
    Class(neg~, raw_items~) =>
      append_class_regex(neg, raw_items, opts.literal_separator, false, out)
  }
}

///|
/// Emit one segment's tokens enforcing POSIX `FNM_PERIOD` when `opts.dot == false`.
fn emit_segment(
  seg : String,
  opts : Options,
  out : StringBuilder,
) -> Unit raise Refused {
  if seg == "" {
    return
  }
  let toks = tokenize_segment(seg, opts)
  if toks.length() == 0 {
    return
  }
  if opts.dot {
    for tok in toks {
      emit_tok(tok, opts, out)
    }
    return
  }
  let first_char = if opts.literal_separator { "[^./]" } else { "[^.]" }
  let tail_star = if opts.literal_separator { "[^/]*" } else { ".*" }
  match toks[0] {
    Lit('.') => {
      out.write_string("\\.")
      for i in 1..<toks.length() {
        emit_tok(toks[i], opts, out)
      }
    }
    Lit(c) => {
      escape_regex_char(c, out)
      for i in 1..<toks.length() {
        emit_tok(toks[i], opts, out)
      }
    }
    AnyChar => {
      out.write_string(first_char)
      for i in 1..<toks.length() {
        emit_tok(toks[i], opts, out)
      }
    }
    Class(neg~, raw_items~) => {
      append_class_regex(neg, raw_items, opts.literal_separator, true, out)
      for i in 1..<toks.length() {
        emit_tok(toks[i], opts, out)
      }
    }
    Star =>
      if toks.length() == 1 {
        out.write_string(first_char)
        out.write_string(tail_star)
      } else {
        let rest_no_dot = StringBuilder()
        let rest_plain = StringBuilder()
        for i in 1..<toks.length() {
          emit_tok(toks[i], opts, rest_plain)
        }
        let mut can_skip_star = true
        match toks[1] {
          Lit('.') | Star => can_skip_star = false
          Lit(c) => {
            escape_regex_char(c, rest_no_dot)
            for i in 2..<toks.length() {
              emit_tok(toks[i], opts, rest_no_dot)
            }
          }
          AnyChar => {
            rest_no_dot.write_string(first_char)
            for i in 2..<toks.length() {
              emit_tok(toks[i], opts, rest_no_dot)
            }
          }
          Class(neg~, raw_items~) => {
            append_class_regex(
              neg,
              raw_items,
              opts.literal_separator,
              true,
              rest_no_dot,
            )
            for i in 2..<toks.length() {
              emit_tok(toks[i], opts, rest_no_dot)
            }
          }
        }
        if can_skip_star {
          out.write_string("(?:")
          out.write_string(rest_no_dot.to_string())
          out.write_char('|')
          out.write_string(first_char)
          out.write_string(tail_star)
          out.write_string(rest_plain.to_string())
          out.write_char(')')
        } else {
          out.write_string(first_char)
          out.write_string(tail_star)
          out.write_string(rest_plain.to_string())
        }
      }
  }
}

///|
fn split_slash_segments(pat : String) -> Array[String] {
  let out : Array[String] = []
  let len = pat.length()
  let mut start = 0
  for i in 0..<len {
    if pat[i] == '/' {
      out.push(pat[start:i].to_owned())
      start = i + 1
    }
  }
  out.push(pat[start:len].to_owned())
  out
}

///|
fn lower_single_glob(pat : String, opts : Options) -> String raise Refused {
  if !opts.literal_separator {
    let out = StringBuilder()
    emit_segment(pat, opts, out)
    return out.to_string()
  }
  let segs = split_slash_segments(pat)
  let non_dot_seg = if opts.dot { "[^/]+" } else { "[^./][^/]*" }
  let any_tail_rel = if opts.dot {
    "(?:[^/]+(?:/[^/]+)*)?"
  } else {
    "(?:[^./][^/]*(?:/[^./][^/]*)*)?"
  }
  let any_tail_nonempty = if opts.dot {
    "[^/]+(?:/[^/]+)*"
  } else {
    "[^./][^/]*(?:/[^./][^/]*)*"
  }
  let clean : Array[String] = []
  for seg in segs {
    if seg == "**" && clean.length() > 0 && clean[clean.length() - 1] == "**" {
      continue
    }
    clean.push(seg)
  }
  let out = StringBuilder()
  let n = clean.length()
  let mut i = 0
  while i < n {
    let seg = clean[i]
    if seg == "**" {
      if n == 1 {
        out.write_string(any_tail_rel)
      } else if i == n - 1 {
        out.write_string("/" + any_tail_rel)
      } else if i == 0 || (i == 1 && clean[0] == "") {
        if i == 1 && clean[0] == "" {
          out.write_char('/')
        }
        out.write_string("(?:" + non_dot_seg + "/)*")
      } else {
        out.write_string("/(?:" + non_dot_seg + "/)*")
      }
      i = i + 1
      continue
    }
    if i > 0 && clean[i - 1] != "**" {
      out.write_char('/')
    }
    if !(seg == "" && (i == 0 || i == n - 1) && n > 1) {
      emit_segment(seg, opts, out)
    }
    i = i + 1
  }
  let s = out.to_string()
  if s == "" && clean.length() > 0 && clean[clean.length() - 1] == "**" {
    return any_tail_nonempty
  }
  s
}
