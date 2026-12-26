// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Outcome of evaluating a path against an `IgnoreMatcher`.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) struct Decision {
  ignored : Bool // Whether the path is excluded by the active rules.
  matched_line : Int32? // 1-based source line of the last matching rule, or None.
  negated : Bool // Whether that last matching rule was a negation (`!`).
}

///|
pub impl Show for Decision with fn output(self, logger) {
  let line_str = match self.matched_line {
    Some(n) => "Some(\{n})"
    None => "None"
  }
  logger.write_string(
    "Decision(ignored=\{self.ignored}, matched_line=\{line_str}, negated=\{self.negated})",
  )
}

///|
priv struct Rule {
  line : Int32
  negated : Bool
  dir_only : Bool
  scope : String
  glob : @glob.Glob
}

///|
/// Ordered `.gitignore` / `.moonignore` rule evaluator with last-match-wins and
/// parent-directory exclusion semantics.
struct IgnoreMatcher {
  case_insensitive : Bool
  rules : Array[Rule]
  mut next_line : Int32
}

///|
/// Construct an empty `IgnoreMatcher`.
pub fn IgnoreMatcher::empty(case_insensitive~ : Bool = false) -> IgnoreMatcher {
  { case_insensitive, rules: [], next_line: 1, }
}

///|
/// Parse `.gitignore`-formatted rules from `text`.
pub fn IgnoreMatcher::parse(
  text : StringView,
  case_insensitive~ : Bool = false,
) -> IgnoreMatcher raise @glob.Refused {
  let m = IgnoreMatcher::empty(case_insensitive~)
  m.add_lines(text)
  m
}

///|
fn trim_unescaped_trailing_spaces(s : String) -> String {
  let chars = s.to_array()
  let mut end = chars.length()
  while end > 0 && chars[end - 1] == ' ' {
    let mut slashes = 0
    let mut k = end - 2
    while k >= 0 && chars[k] == '\\' {
      slashes = slashes + 1
      k = k - 1
    }
    if slashes % 2 == 1 {
      break
    }
    end = end - 1
  }
  String::from_array(chars[0:end])
}

///|
fn escape_gitignore_braces(s : String) -> String {
  let chars = s.to_array()
  let out = StringBuilder()
  let mut i = 0
  let len = chars.length()
  while i < len {
    let ch = chars[i]
    if ch == '\\' && i + 1 < len {
      out.write_char(ch)
      out.write_char(chars[i + 1])
      i = i + 2
    } else if ch == '{' || ch == '}' {
      out.write_char('\\')
      out.write_char(ch)
      i = i + 1
    } else {
      out.write_char(ch)
      i = i + 1
    }
  }
  out.to_string()
}

///|
fn ends_with_unescaped_slash(s : String) -> Bool {
  let chars = s.to_array()
  let len = chars.length()
  if len == 0 || chars[len - 1] != '/' {
    return false
  }
  let mut slashes = 0
  let mut k = len - 2
  while k >= 0 && chars[k] == '\\' {
    slashes = slashes + 1
    k = k - 1
  }
  slashes % 2 == 0
}

///|
fn has_slash(s : String) -> Bool {
  for ch in s {
    if ch == '/' {
      return true
    }
  }
  false
}

///|
fn compile_rule(
  raw_line : String,
  line_no : Int32,
  case_insensitive : Bool,
  scope : String,
) -> Rule? raise @glob.Refused {
  let line = if raw_line.has_suffix("\r") {
    raw_line[0:raw_line.length() - 1].to_owned()
  } else {
    raw_line
  }
  let trimmed = trim_unescaped_trailing_spaces(line)
  if trimmed == "" || trimmed.has_prefix("#") {
    return None
  }
  let mut negated = false
  let mut body = trimmed
  if body.has_prefix("!") {
    negated = true
    body = body[1:body.length()].to_owned()
  }
  if body == "" {
    return None
  }
  let mut dir_only = false
  if ends_with_unescaped_slash(body) {
    dir_only = true
    body = body[0:body.length() - 1].to_owned()
  }
  if body == "" {
    return None
  }
  let anchored = has_slash(body)
  let clean_body = if anchored && body.has_prefix("/") {
    body[1:body.length()].to_owned()
  } else {
    body
  }
  if clean_body == "" {
    return None
  }
  let escaped = escape_gitignore_braces(clean_body)
  let glob_pat = if anchored { escaped } else { "**/" + escaped }
  let glob = @glob.Glob::compile(glob_pat, options={
    ..@glob.Options::default(),
    case_insensitive,
    dot: true,
    literal_separator: true,
  })
  Some({ line: line_no, negated, dir_only, scope, glob, })
}

///|
fn parse_rules_into(
  out : Array[Rule],
  start_line : Int32,
  case_insensitive : Bool,
  scope : String,
  text : StringView,
) -> Int32 raise @glob.Refused {
  let s = text.to_owned()
  let len = s.length()
  let mut start = 0
  let mut line_no = start_line
  for i in 0..<len {
    if s[i] == '\n' {
      let line = s[start:i].to_owned()
      match compile_rule(line, line_no, case_insensitive, scope) {
        Some(rule) => out.push(rule)
        None => ()
      }
      line_no = line_no + 1
      start = i + 1
    }
  }
  if start < len {
    let line = s[start:len].to_owned()
    match compile_rule(line, line_no, case_insensitive, scope) {
      Some(rule) => out.push(rule)
      None => ()
    }
    line_no = line_no + 1
  }
  line_no
}

///|
/// Append rules parsed from additional `.gitignore` lines scoped to the root.
pub fn IgnoreMatcher::add_lines(
  self : IgnoreMatcher,
  text : StringView,
) -> Unit raise @glob.Refused {
  self.add_scoped_lines("", text)
}

///|
/// Append `.gitignore` / `.moonignore` rules anchored to subdirectory `dir`
/// (empty string means repository root), matching Git's nested ignore stacking.
pub fn IgnoreMatcher::add_scoped_lines(
  self : IgnoreMatcher,
  dir : StringView,
  text : StringView,
) -> Unit raise @glob.Refused {
  let scope = normalize_candidate(dir)
  self.next_line = parse_rules_into(
    self.rules,
    self.next_line,
    self.case_insensitive,
    scope,
    text,
  )
}

///|
/// Number of active compiled rules stored in this matcher.
pub fn IgnoreMatcher::rule_count(self : IgnoreMatcher) -> Int32 {
  self.rules.length()
}

///|
fn eval_rule_list(
  rules : Array[Rule],
  candidate : String,
  is_dir : Bool,
  init : Decision,
) -> Decision {
  let mut ignored = init.ignored
  let mut matched_line = init.matched_line
  let mut negated = init.negated
  for rule in rules {
    if rule.dir_only && !is_dir {
      continue
    }
    let rel_opt : String? = if rule.scope == "" {
      Some(candidate)
    } else {
      let prefix = rule.scope + "/"
      if candidate.has_prefix(prefix) {
        Some(candidate[prefix.length():candidate.length()].to_owned())
      } else {
        None
      }
    }
    match rel_opt {
      Some(rel) if rule.glob.matches(rel) => {
        ignored = !rule.negated
        matched_line = Some(rule.line)
        negated = rule.negated
      }
      _ => ()
    }
  }
  { ignored, matched_line, negated, }
}

///|
fn IgnoreMatcher::eval_single(
  self : IgnoreMatcher,
  candidate : String,
  is_dir : Bool,
) -> Decision {
  eval_rule_list(self.rules, candidate, is_dir, {
    ignored: false,
    matched_line: None,
    negated: false,
  })
}

///|
fn normalize_candidate(path : StringView) -> String {
  let sb = StringBuilder()
  for ch in path {
    if ch == '\\' {
      sb.write_char('/')
    } else {
      sb.write_char(ch)
    }
  }
  let mut s = sb.to_string()
  while s.has_prefix("/") {
    s = s[1:s.length()].to_owned()
  }
  while s.length() > 0 && s.has_suffix("/") {
    s = s[0:s.length() - 1].to_owned()
  }
  s
}

///|
/// Decide whether `path` (directory when `is_dir=true`) is ignored, checking ancestor
/// directories first so un-ignoring a nested path cannot bypass an ignored parent.
pub fn IgnoreMatcher::decide(
  self : IgnoreMatcher,
  path : StringView,
  is_dir~ : Bool = false,
) -> Decision {
  let norm = normalize_candidate(path)
  if norm == "" {
    return { ignored: false, matched_line: None, negated: false, }
  }
  let len = norm.length()
  for i in 0..<len {
    if norm[i] == '/' {
      let anc = norm[0:i].to_owned()
      let dec = self.eval_single(anc, true)
      if dec.ignored {
        return dec
      }
    }
  }
  self.eval_single(norm, is_dir)
}

///|
/// Convenience boolean check returning `self.decide(path, is_dir~).ignored`.
pub fn IgnoreMatcher::is_ignored(
  self : IgnoreMatcher,
  path : StringView,
  is_dir~ : Bool = false,
) -> Bool {
  self.decide(path, is_dir~).ignored
}
