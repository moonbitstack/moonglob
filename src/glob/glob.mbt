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
  Exceeded(limit~ : Int32, got~ : Int32) // Brace alternation expansion exceeded `Options::max_alternations`.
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
    Exceeded(limit~, got~) =>
      logger.write_string("Exceeded(limit=\{limit}, got=\{got})")
  }
}

///|
/// Matching behavior flags for glob compilation.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) struct Options {
  case_insensitive : Bool // Fold pattern and candidate with Unicode case folding.
  dot : Bool // Allow wildcards to match a leading '.' in a segment.
  literal_separator : Bool // Keep '*' and '?' from crossing '/'.
  max_alternations : Int32 // Maximum expanded brace branches before raising `Exceeded`.
}

///|
/// Library preset for `Options`: case-sensitive, hidden `.` protected, `/` literal, 4096 brace cap.
pub let options : Options = {
  case_insensitive: false,
  dot: false,
  literal_separator: true,
  max_alternations: 4096,
}

///|
/// Standard strict shell glob options: case-sensitive, hidden `.` files protected, `/` explicit.
pub fn Options::default() -> Options {
  options
}

///|
pub impl Default for Options with fn default() -> Options {
  options
}

///|
pub impl @moonknob.Mergeable for Options with fn merge_into(
  self,
  other,
  merge,
  prefix,
) {
  let key = fn(name : String) -> String {
    if prefix.length() == 0 {
      name
    } else {
      @moonknob.Merge::scoped_name(prefix, name)
    }
  }
  {
    case_insensitive: merge.pick(
      key("case_insensitive"),
      self.case_insensitive,
      Some(other.case_insensitive),
    ),
    dot: merge.pick(key("dot"), self.dot, Some(other.dot)),
    literal_separator: merge.pick(
      key("literal_separator"),
      self.literal_separator,
      Some(other.literal_separator),
    ),
    max_alternations: merge.pick(
      key("max_alternations"),
      self.max_alternations,
      Some(other.max_alternations),
    ),
  }
}

///|
/// Resolve an `Options` record through `@moonknob.Merge` (`Preset < Config < Flat`).
#callsite(autofill(loc))
pub fn Options::resolve(
  config~ : Options = options,
  case_insensitive? : Bool,
  dot? : Bool,
  literal_separator? : Bool,
  max_alternations? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[Options] = Ignore,
  loc~ : SourceLoc,
) -> Options {
  let m = @moonknob.Merge::new(wins)
  let merged : Options = {
    case_insensitive: m.pick(
      "case_insensitive",
      config.case_insensitive,
      case_insensitive,
    ),
    dot: m.pick("dot", config.dot, dot),
    literal_separator: m.pick(
      "literal_separator",
      config.literal_separator,
      literal_separator,
    ),
    max_alternations: m.pick(
      "max_alternations",
      config.max_alternations,
      max_alternations,
    ),
  }
  m.settle(clash, config, merged, "moonglob/glob: options and arguments", loc~)
}

///|
priv enum GlobKind {
  Single(@moonregex.Pattern)
  Any(Array[Glob])
  All(Array[Glob])
  Not(Glob)
}

///|
/// Compiled glob pattern backed by a linear-time `@moonregex.Pattern`.
struct Glob {
  raw : String
  regex_src : String
  opts : Options
  kind : GlobKind
}

///|
fn skip_class_end(chars : Array[Char], start : Int32) -> Int32 raise Refused {
  let len = chars.length()
  let mut j = start + 1
  if j < len && (chars[j] == '!' || chars[j] == '^') {
    j = j + 1
  }
  let mut first = true
  while j < len && !(chars[j] == ']' && !first) {
    first = false
    if chars[j] == '\\' && j + 1 < len {
      j = j + 2
    } else if chars[j] == '[' && j + 1 < len && chars[j + 1] == ':' {
      let mut k = j + 2
      while k + 1 < len && !(chars[k] == ':' && chars[k + 1] == ']') {
        k = k + 1
      }
      if k + 1 < len && chars[k] == ':' && chars[k + 1] == ']' {
        j = k + 2
      } else {
        j = j + 1
      }
    } else {
      j = j + 1
    }
  }
  if j >= len {
    raise UnclosedClass(start)
  }
  j
}

///|
/// Expand top-level / nested `{a,b}` brace alternations into linear regex-ready glob alternatives.
fn expand_braces(pat : String, max_alts : Int32) -> Array[String] raise Refused {
  let cap = if max_alts > 0 { max_alts } else { 1 }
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
        let j = skip_class_end(chars, i)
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
          if alts.length() + branch_list.length() > cap {
            raise Exceeded(limit=cap, got=alts.length() + branch_list.length())
          }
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
        let rlen = results.length()
        let alen = alts.length()
        if alen > 0 && rlen > cap / alen {
          let got = if rlen <= 1000000000 / alen {
            rlen * alen
          } else {
            cap + 1
          }
          raise Exceeded(limit=cap, got~)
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
/// Compile a glob pattern string with `options` into a `Glob` matcher.
pub fn Glob::compile(
  pattern : StringView,
  options~ : Options = Options::default(),
) -> Glob raise Refused {
  let raw = pattern.to_owned()
  if raw == "" {
    raise EmptyPattern
  }
  let expanded = expand_braces(raw, options.max_alternations)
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
  { raw, regex_src, opts: options, kind: Single(re), }
}

///|
/// Test whether `candidate` matches the compiled glob in full.
pub fn Glob::matches(self : Glob, candidate : StringView) -> Bool {
  match self.kind {
    Single(re) => {
      let norm = normalize_seps(candidate)
      let text = if self.opts.case_insensitive {
        @moonucd.fold(norm)
      } else {
        norm
      }
      let hit = re.full(text) catch { _ => None }
      hit is Some(_)
    }
    Any(gs) => {
      for g in gs {
        if g.matches(candidate) {
          return true
        }
      }
      false
    }
    All(gs) => {
      for g in gs {
        if !g.matches(candidate) {
          return false
        }
      }
      true
    }
    Not(g) => !g.matches(candidate)
  }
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
/// Options active on this compiled glob.
pub fn Glob::options(self : Glob) -> Options {
  self.opts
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
