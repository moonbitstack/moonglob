// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv enum SegTok {
  Lit(Char)
  Star
  AnyChar
  Class(neg~ : Bool, raw_items~ : Array[(Char, Char)])
}

///|
fn normalize_seps(s : StringView) -> String {
  let out = StringBuilder()
  for ch in s {
    if ch == '\\' {
      out.write_char('/')
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
fn write_hex_byte(code : Int32, out : StringBuilder) -> Unit {
  let digits = "0123456789abcdef"
  let hi = (code >> 4) & 0xF
  let lo = code & 0xF
  out.write_string("\\x")
  out.write_char(digits[hi].to_int().unsafe_to_char())
  out.write_char(digits[lo].to_int().unsafe_to_char())
}

///|
fn escape_regex_char(ch : Char, out : StringBuilder) -> Unit {
  let code = ch.to_int()
  if code < 0x20 || code == 0x7F {
    write_hex_byte(code, out)
    return
  }
  match ch {
    '.'
    | '+'
    | '*'
    | '?'
    | '^'
    | '$'
    | '('
    | ')'
    | '['
    | ']'
    | '{'
    | '}'
    | '|'
    | '\\' => {
      out.write_char('\\')
      out.write_char(ch)
    }
    _ => out.write_char(ch)
  }
}

///|
fn escape_class_char(ch : Char, out : StringBuilder) -> Unit {
  let code = ch.to_int()
  if code < 0x20 || code == 0x7F {
    write_hex_byte(code, out)
    return
  }
  match ch {
    '\\' | ']' | '-' | '^' | '/' => {
      out.write_char('\\')
      out.write_char(ch)
    }
    _ => out.write_char(ch)
  }
}

///|
fn append_class_regex(
  neg : Bool,
  items : Array[(Char, Char)],
  literal_sep : Bool,
  forbid_dot : Bool,
  out : StringBuilder,
) -> Unit {
  if neg {
    out.write_string("[^")
    if literal_sep {
      out.write_char('/')
    }
    if forbid_dot {
      out.write_char('.')
    }
    for pair in items {
      let (lo, hi) = pair
      if lo == hi {
        escape_class_char(lo, out)
      } else {
        escape_class_char(lo, out)
        out.write_char('-')
        escape_class_char(hi, out)
      }
    }
    out.write_char(']')
    return
  }
  let filtered : Array[(Char, Char)] = []
  for pair in items {
    let (lo, hi) = pair
    if lo == hi {
      if (literal_sep && lo == '/') || (forbid_dot && lo == '.') {
        continue
      }
      filtered.push((lo, hi))
    } else {
      let mut cur = lo.to_int()
      let end = hi.to_int()
      while cur <= end {
        let ch = cur.unsafe_to_char()
        if (literal_sep && ch == '/') || (forbid_dot && ch == '.') {
          cur = cur + 1
          continue
        }
        let start = cur
        while cur + 1 <= end {
          let nxt = (cur + 1).unsafe_to_char()
          if (literal_sep && nxt == '/') || (forbid_dot && nxt == '.') {
            break
          }
          cur = cur + 1
        }
        filtered.push((start.unsafe_to_char(), cur.unsafe_to_char()))
        cur = cur + 1
      }
    }
  }
  if filtered.length() == 0 {
    out.write_string("a^")
    return
  }
  out.write_char('[')
  for pair in filtered {
    let (lo, hi) = pair
    if lo == hi {
      escape_class_char(lo, out)
    } else {
      escape_class_char(lo, out)
      out.write_char('-')
      escape_class_char(hi, out)
    }
  }
  out.write_char(']')
}

///|
fn fold_char(ch : Char, case_insensitive : Bool) -> String {
  let sb = StringBuilder()
  sb.write_char(ch)
  let s = sb.to_string()
  if case_insensitive {
    @moonucd.fold(s)
  } else {
    s
  }
}

///|
fn fold_class_pair(
  lo : Char,
  hi : Char,
  case_insensitive : Bool,
) -> Array[(Char, Char)] {
  if !case_insensitive {
    return [(lo, hi)]
  }
  let fl = fold_char(lo, true)
  let fh = fold_char(hi, true)
  if fl.length() == 1 && fh.length() == 1 {
    let c1 = fl[0].to_int().unsafe_to_char()
    let c2 = fh[0].to_int().unsafe_to_char()
    let pair = if c1 <= c2 { (c1, c2) } else { (c2, c1) }
    if lo != c1 || hi != c2 {
      return [pair, (lo, hi)]
    }
    return [pair]
  }
  [(lo, hi)]
}

///|
fn posix_class_items(name : String) -> Array[(Char, Char)]? {
  match name {
    "alnum" => Some([('0', '9'), ('A', 'Z'), ('a', 'z')])
    "alpha" => Some([('A', 'Z'), ('a', 'z')])
    "ascii" => Some([('\u{00}', '\u{7F}')])
    "blank" => Some([(' ', ' '), ('\t', '\t')])
    "cntrl" => Some([('\u{00}', '\u{1F}'), ('\u{7F}', '\u{7F}')])
    "digit" => Some([('0', '9')])
    "graph" => Some([('!', '~')])
    "lower" => Some([('a', 'z')])
    "print" => Some([(' ', '~')])
    "punct" => Some([('!', '/'), (':', '@'), ('[', '`'), ('{', '~')])
    "space" => Some([(' ', ' '), ('\t', '\r')])
    "upper" => Some([('A', 'Z')])
    "word" => Some([('0', '9'), ('A', 'Z'), ('_', '_'), ('a', 'z')])
    "xdigit" => Some([('0', '9'), ('A', 'F'), ('a', 'f')])
    _ => None
  }
}

///|
fn parse_char_class(
  chars : Array[Char],
  start_idx : Int32,
  opts : Options,
) -> (SegTok, Int32) raise Refused {
  let len = chars.length()
  let mut i = start_idx + 1
  let mut neg = false
  if i < len && (chars[i] == '!' || chars[i] == '^') {
    neg = true
    i = i + 1
  }
  let items : Array[(Char, Char)] = []
  let mut first = true
  while i < len {
    let ch = chars[i]
    if ch == ']' && !first {
      return (Class(neg~, raw_items=items), i + 1)
    }
    first = false
    if ch == '[' && i + 1 < len && chars[i + 1] == ':' {
      let mut j = i + 2
      while j + 1 < len && !(chars[j] == ':' && chars[j + 1] == ']') {
        j = j + 1
      }
      if j + 1 < len && chars[j] == ':' && chars[j + 1] == ']' {
        let cname = String::from_array(chars[i + 2:j])
        match posix_class_items(cname) {
          Some(pairs) => {
            for p in pairs {
              for fp in fold_class_pair(p.0, p.1, opts.case_insensitive) {
                items.push(fp)
              }
            }
            i = j + 2
            continue
          }
          None => ()
        }
      }
    }
    let cur = if ch == '\\' && i + 1 < len {
      i = i + 1
      chars[i]
    } else {
      ch
    }
    if i + 2 < len && chars[i + 1] == '-' && chars[i + 2] != ']' {
      let mut hi = chars[i + 2]
      let mut next_i = i + 3
      if hi == '\\' && next_i < len {
        hi = chars[i + 3]
        next_i = i + 4
      }
      if hi < cur {
        raise InvalidRange("\{cur}-\{hi}")
      }
      for p in fold_class_pair(cur, hi, opts.case_insensitive) {
        items.push(p)
      }
      i = next_i
    } else {
      if opts.case_insensitive {
        let folded = fold_char(cur, true)
        if folded.length() == 1 {
          let fc = folded[0].to_int().unsafe_to_char()
          items.push((fc, fc))
        }
      }
      items.push((cur, cur))
      i = i + 1
    }
  }
  raise UnclosedClass(start_idx)
}
