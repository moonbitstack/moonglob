// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Why a glob pattern failed to compile.
#derive(Eq, Debug)
pub(all) suberror Refused {
  UnclosedClass(Int32) // Character class `[` lacked a closing `]`.
  UnclosedAlternation(Int32) // Brace alternation `{` lacked a closing `}`.
  InvalidRange(String) // Character range inside `[...]` had inverted endpoints.
  EmptyPattern // An empty glob pattern cannot be compiled.
  InvalidRegex(String) // Underlying finite-automaton compilation rejected the lowered pattern.
}

///|
pub impl Show for Refused with fn output(self, logger) {
  match self {
    UnclosedClass(idx) => logger.write_string("UnclosedClass(\{idx})")
    UnclosedAlternation(idx) =>
      logger.write_string("UnclosedAlternation(\{idx})")
    InvalidRange(msg) => logger.write_string("InvalidRange(\"\{msg}\")")
    EmptyPattern => logger.write_string("EmptyPattern")
    InvalidRegex(msg) => logger.write_string("InvalidRegex(\"\{msg}\")")
  }
}

///|
/// Matching behavior flags for glob compilation.
#derive(Eq, Debug)
pub(all) struct Options {
  case_insensitive : Bool // Fold pattern and candidate with Unicode case folding.
  dot : Bool // Allow wildcards to match a leading '.' in a segment.
  literal_separator : Bool // Keep '*' and '?' from crossing '/'.
}

///|
/// Standard strict shell glob options: case-sensitive, hidden `.` files protected, `/` explicit.
pub fn Options::default() -> Options {
  { case_insensitive: false, dot: false, literal_separator: true, }
}

///|
/// Compiled glob pattern backed by a linear-time `@moonregex.Pattern`.
struct Glob {
  raw : String
  regex_src : String
  opts : Options
  re : @moonregex.Pattern
}

///|
/// Set of compiled globs matched independently over candidate paths.
struct GlobSet {
  globs : Array[Glob]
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
fn escape_regex_char(ch : Char, out : StringBuilder) -> Unit {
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
priv enum SegTok {
  Lit(Char)
  Star
  AnyChar
  Class(neg~ : Bool, raw_items~ : Array[(Char, Char)])
}

///|
fn escape_class_char(ch : Char, out : StringBuilder) -> Unit {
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
  // Positive character class: filter out `/` (if literal_sep) and leading `.` (if forbid_dot).
  let filtered : Array[(Char, Char)] = []
  for pair in items {
    let (lo, hi) = pair
    if lo == hi {
      if (literal_sep && lo == '/') || (forbid_dot && lo == '.') {
        continue
      }
      filtered.push((lo, hi))
    } else {
      // Split range around `/` or `.` if excluded so character classes remain exact.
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
    // Impossible match in Thompson NFA: match end-then-char `[^\s\S]` fallback `a^`.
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
  if !case_insensitive {
    let sb = StringBuilder()
    sb.write_char(ch)
    return sb.to_string()
  }
  let sb = StringBuilder()
  sb.write_char(ch)
  @moonucd.fold(sb.to_string())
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
    let mut pairs : Array[(Char, Char)] = if c1 <= c2 {
      [(c1, c2)]
    } else {
      [(c2, c1)]
    }
    // Also preserve uppercase letters if pattern specified uppercase explicitly alongside fold.
    if lo != c1 || hi != c2 {
      pairs = [(c1, c2), (lo, hi)]
    }
    return pairs
  }
  [(lo, hi)]
}

///|
fn posix_class_items(name : String) -> Array[(Char, Char)]? {
  match name {
    "alpha" => Some([('A', 'Z'), ('a', 'z')])
    "digit" => Some([('0', '9')])
    "alnum" => Some([('0', '9'), ('A', 'Z'), ('a', 'z')])
    "lower" => Some([('a', 'z')])
    "upper" => Some([('A', 'Z')])
    "xdigit" => Some([('0', '9'), ('A', 'F'), ('a', 'f')])
    "space" => Some([(' ', ' '), ('\t', '\r')])
    "blank" => Some([(' ', ' '), ('\t', '\t')])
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
    // Support POSIX character classes such as [:digit:], [:alpha:], [:xdigit:].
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
          items.push(
            (
              folded[0].to_int().unsafe_to_char(),
              folded[0].to_int().unsafe_to_char(),
            ),
          )
        }
      }
      items.push((cur, cur))
      i = i + 1
    }
  }
  raise UnclosedClass(start_idx)
}

///|
/// Expand top-level / nested `{a,b}` brace alternations into linear regex-ready glob alternatives.
fn expand_braces(pat : String) -> Array[String] raise Refused {
  let chars = pat.to_array()
  let len = chars.length()
  fn parse_seq(
    pos : Int32,
    stop_brace : Bool,
  ) -> (Array[String], Int32) raise Refused {
    let mut results = [""]
    let mut i = pos
    while i < len {
      let ch = chars[i]
      if ch == '[' {
        let mut j = i + 1
        if j < len && (chars[j] == '!' || chars[j] == '^') {
          j = j + 1
        }
        let mut first = true
        while j < len && !(chars[j] == ']' && !first) {
          first = false
          if chars[j] == '\\' && j + 1 < len {
            j = j + 2
          } else {
            j = j + 1
          }
        }
        if j >= len {
          raise UnclosedClass(i)
        }
        let cls = String::from_array(chars[i:j + 1])
        results = results.map(fn(p) { p + cls })
        i = j + 1
      } else if ch == '\\' && i + 1 < len {
        let esc = String::from_array([ch, chars[i + 1]])
        results = results.map(fn(p) { p + esc })
        i = i + 2
      } else if ch == '{' {
        let open_pos = i
        i = i + 1
        let alts : Array[String] = []
        let mut done = false
        while !done {
          let (branch_list, next_i) = parse_seq(i, true)
          for b in branch_list {
            alts.push(b)
          }
          if next_i >= len {
            raise UnclosedAlternation(open_pos)
          }
          if chars[next_i] == ',' {
            i = next_i + 1
          } else if chars[next_i] == '}' {
            i = next_i + 1
            done = true
          }
        }
        let combined : Array[String] = []
        for p in results {
          for a in alts {
            combined.push(p + a)
          }
        }
        results = combined
      } else if stop_brace && (ch == ',' || ch == '}') {
        return (results, i)
      } else {
        let s = ch.to_string()
        results = results.map(fn(p) { p + s })
        i = i + 1
      }
    }
    if stop_brace {
      raise UnclosedAlternation(pos - 1)
    }
    (results, i)
  }

  let (expanded, _) = parse_seq(0, false)
  expanded
}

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
        // `*` followed by rest: either match rest non-dot-starting (0 chars matched by `*`),
        // or match 1+ chars starting with non-dot followed by rest.
        let rest_no_dot = StringBuilder()
        let sub_raw = toks[1:toks.length()]
        // Build segment string from tail? Easier: check second token for leading dot possibility
        let rest_plain = StringBuilder()
        for i in 1..<toks.length() {
          emit_tok(toks[i], opts, rest_plain)
        }
        let mut can_skip_star = true
        match sub_raw[0] {
          Lit('.') => can_skip_star = false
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
          Star => can_skip_star = false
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
  // Collapse consecutive `**` segments into one `**`.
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
        // Standalone `**`
        out.write_string(any_tail_rel)
        i = i + 1
      } else if i == n - 1 {
        // Trailing `/**`: matches `/` followed by anything inside.
        out.write_string("/" + any_tail_rel)
        i = i + 1
      } else if i == 0 || (i == 1 && clean[0] == "") {
        // Leading `**/` or `/**/`: zero or more directory prefixes.
        if i == 1 && clean[0] == "" {
          out.write_char('/')
        }
        out.write_string("(?:" + non_dot_seg + "/)*")
        i = i + 1
      } else {
        // Interior `a/**/b`: match `/` or `/dirs/`.
        out.write_string("/(?:" + non_dot_seg + "/)*")
        i = i + 1
      }
      continue
    }
    if i > 0 && clean[i - 1] != "**" {
      out.write_char('/')
    }
    if seg == "" && i == 0 && n > 1 {
      // Leading `/` will be emitted when entering the next segment.
      ()
    } else if seg == "" && i == n - 1 {
      // trailing `/` already covered by `i > 0` separator above
      ()
    } else {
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

///|
/// Compile a glob pattern string with `options` into a `Glob` matcher.
pub fn Glob::compile(
  pattern : StringView,
  options~ : Options = Options::default(),
) -> Glob raise Refused {
  let raw = pattern.to_owned()
  if raw == "" {
    raise EmptyPattern
  }
  let expanded = expand_braces(raw)
  let regex_sb = StringBuilder()
  if expanded.length() > 1 {
    regex_sb.write_string("(?:")
  }
  for idx, alt in expanded {
    if idx > 0 {
      regex_sb.write_char('|')
    }
    regex_sb.write_string(lower_single_glob(alt, options))
  }
  if expanded.length() > 1 {
    regex_sb.write_char(')')
  }
  let regex_src = regex_sb.to_string()
  let re = @moonregex.compile(regex_src) catch {
    err => raise InvalidRegex(err.to_string())
  }
  { raw, regex_src, opts: options, re, }
}

///|
/// Test whether `candidate` matches the compiled glob in full.
pub fn Glob::matches(self : Glob, candidate : StringView) -> Bool {
  let norm = normalize_seps(candidate)
  let text = if self.opts.case_insensitive { @moonucd.fold(norm) } else { norm }
  let hit = self.re.full(text) catch { _ => None }
  hit is Some(_)
}

///|
/// Original uncompiled glob pattern text.
pub fn Glob::pattern(self : Glob) -> String {
  self.raw
}

///|
/// Regular expression lowered from this glob pattern.
pub fn Glob::regex_source(self : Glob) -> String {
  self.regex_src
}

///|
/// Compile multiple patterns into a batch `GlobSet`.
pub fn GlobSet::compile(
  patterns : ArrayView[String],
  options~ : Options = Options::default(),
) -> GlobSet raise Refused {
  let globs : Array[Glob] = []
  for p in patterns {
    globs.push(Glob::compile(p, options~))
  }
  { globs, }
}

///|
/// Whether any pattern in the set matches `candidate`.
pub fn GlobSet::matches(self : GlobSet, candidate : StringView) -> Bool {
  for g in self.globs {
    if g.matches(candidate) {
      return true
    }
  }
  false
}

///|
/// Return sorted indices of every pattern in the set matching `candidate`.
pub fn GlobSet::matching_indices(
  self : GlobSet,
  candidate : StringView,
) -> Array[Int32] {
  let hits : Array[Int32] = []
  for i, g in self.globs {
    if g.matches(candidate) {
      hits.push(i)
    }
  }
  hits
}

///|
/// Number of patterns inside the set.
pub fn GlobSet::length(self : GlobSet) -> Int32 {
  self.globs.length()
}

///|
/// One-shot convenience match for `pattern` against `candidate`.
pub fn glob_match(
  pattern : StringView,
  candidate : StringView,
  options~ : Options = Options::default(),
) -> Bool raise Refused {
  Glob::compile(pattern, options~).matches(candidate)
}
