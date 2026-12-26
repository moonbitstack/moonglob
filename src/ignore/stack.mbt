// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct IgnoreFrame {
  rules : Array[Rule]
  parent : IgnoreFrame?
  depth : Int32
  total_rules : Int32
  next_line : Int32
}

///|
/// Copy-on-write hierarchical ignore rule stack supporting $O(1)$ `fork` for
/// sibling or parallel directory traversal without mutating shared ancestor frames.
struct IgnoreStack {
  case_insensitive : Bool
  mut top : IgnoreFrame?
}

///|
/// Construct an empty `IgnoreStack`.
pub fn IgnoreStack::empty(case_insensitive~ : Bool = false) -> IgnoreStack {
  { case_insensitive, top: None, }
}

///|
/// Push a new immutable rule layer scoped to subdirectory `dir` (empty string for root).
pub fn IgnoreStack::push_dir(
  self : IgnoreStack,
  dir : StringView,
  text : StringView,
) -> Unit raise @glob.Refused {
  let scope = normalize_candidate(dir)
  let (prev_depth, prev_total, start_line) = match self.top {
    Some(f) => (f.depth, f.total_rules, f.next_line)
    None => (0, 0, 1)
  }
  let rules : Array[Rule] = []
  let next_line = parse_rules_into(
    rules,
    start_line,
    self.case_insensitive,
    scope,
    text,
  )
  self.top = Some({
    rules,
    parent: self.top,
    depth: prev_depth + 1,
    total_rules: prev_total + rules.length(),
    next_line,
  })
}

///|
/// Pop the topmost rule layer; returns `false` when the stack is already empty.
pub fn IgnoreStack::pop_dir(self : IgnoreStack) -> Bool {
  match self.top {
    Some(f) => {
      self.top = f.parent
      true
    }
    None => false
  }
}

///|
/// Create an $O(1)$ copy-on-write fork sharing all immutable ancestor frames.
pub fn IgnoreStack::fork(self : IgnoreStack) -> IgnoreStack {
  { case_insensitive: self.case_insensitive, top: self.top, }
}

///|
/// Number of pushed ignore frames on this stack.
pub fn IgnoreStack::depth(self : IgnoreStack) -> Int32 {
  match self.top {
    Some(f) => f.depth
    None => 0
  }
}

///|
/// Total compiled rules across all frames currently on this stack.
pub fn IgnoreStack::rule_count(self : IgnoreStack) -> Int32 {
  match self.top {
    Some(f) => f.total_rules
    None => 0
  }
}

///|
fn IgnoreStack::ordered_frames(self : IgnoreStack) -> Array[IgnoreFrame] {
  let rev : Array[IgnoreFrame] = []
  let mut cur = self.top
  while cur is Some(f) {
    rev.push(f)
    cur = f.parent
  }
  let out : Array[IgnoreFrame] = []
  let mut i = rev.length() - 1
  while i >= 0 {
    out.push(rev[i])
    i = i - 1
  }
  out
}

///|
fn eval_frames(
  frames : Array[IgnoreFrame],
  candidate : String,
  is_dir : Bool,
) -> Decision {
  let mut dec : Decision = {
    ignored: false,
    matched_line: None,
    negated: false,
  }
  for frame in frames {
    dec = eval_rule_list(frame.rules, candidate, is_dir, dec)
  }
  dec
}

///|
/// Evaluate `path` across all frames in bottom-to-top precedence with parent-exclusion dominance.
pub fn IgnoreStack::decide(
  self : IgnoreStack,
  path : StringView,
  is_dir~ : Bool = false,
) -> Decision {
  let norm = normalize_candidate(path)
  if norm == "" || self.top is None {
    return { ignored: false, matched_line: None, negated: false, }
  }
  let frames = self.ordered_frames()
  let len = norm.length()
  for i in 0..<len {
    if norm[i] == '/' {
      let anc = norm[0:i].to_owned()
      let dec = eval_frames(frames, anc, true)
      if dec.ignored {
        return dec
      }
    }
  }
  eval_frames(frames, norm, is_dir)
}

///|
/// Convenience boolean check returning `self.decide(path, is_dir~).ignored`.
pub fn IgnoreStack::is_ignored(
  self : IgnoreStack,
  path : StringView,
  is_dir~ : Bool = false,
) -> Bool {
  self.decide(path, is_dir~).ignored
}

///|
/// Precedence verdict returned by `OverrideMatcher::decide`.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) enum OverrideDecision {
  Whitelist // Explicitly admitted with highest precedence.
  Ignore // Explicitly excluded with highest precedence.
  Neutral // No override rule matched; defer to lower-priority matchers.
}

///|
pub impl Show for OverrideDecision with fn output(self, logger) {
  match self {
    Whitelist => logger.write_string("Whitelist")
    Ignore => logger.write_string("Ignore")
    Neutral => logger.write_string("Neutral")
  }
}

///|
priv struct OverrideRule {
  is_ignore : Bool
  dir_only : Bool
  glob : @glob.Glob
}

///|
/// Highest-precedence CLI override matcher (`--glob '*.mbt'` whitelists and
/// `--glob '!target/**'` exclusions) layered above `.gitignore` / `.moonignore`.
struct OverrideMatcher {
  case_insensitive : Bool
  rules : Array[OverrideRule]
}

///|
/// Construct an empty `OverrideMatcher`.
pub fn OverrideMatcher::empty(
  case_insensitive~ : Bool = false,
) -> OverrideMatcher {
  { case_insensitive, rules: [], }
}

///|
fn compile_override_rule(
  pattern : StringView,
  is_ignore : Bool,
  case_insensitive : Bool,
) -> OverrideRule? raise @glob.Refused {
  let mut body = pattern.to_owned()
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
  let glob_pat = if anchored { clean_body } else { "**/" + clean_body }
  let glob = @glob.Glob::compile(glob_pat, options={
    ..@glob.Options::default(),
    case_insensitive,
    dot: true,
    literal_separator: true,
  })
  Some({ is_ignore, dir_only, glob, })
}

///|
/// Add an override pattern: a leading `!` registers an `Ignore` rule, otherwise a `Whitelist` rule.
pub fn OverrideMatcher::add(
  self : OverrideMatcher,
  pattern : StringView,
) -> Unit raise @glob.Refused {
  let raw = pattern.to_owned()
  let trimmed = trim_unescaped_trailing_spaces(raw)
  if trimmed == "" || trimmed.has_prefix("#") {
    return
  }
  let (is_ignore, body) = if trimmed.has_prefix("!") {
    (true, trimmed[1:trimmed.length()].to_owned())
  } else {
    (false, trimmed)
  }
  match compile_override_rule(body, is_ignore, self.case_insensitive) {
    Some(r) => self.rules.push(r)
    None => ()
  }
}

///|
/// Explicitly add a `Whitelist` override rule without `!` prefix parsing.
pub fn OverrideMatcher::add_whitelist(
  self : OverrideMatcher,
  pattern : StringView,
) -> Unit raise @glob.Refused {
  match compile_override_rule(pattern, false, self.case_insensitive) {
    Some(r) => self.rules.push(r)
    None => ()
  }
}

///|
/// Explicitly add an `Ignore` override rule without `!` prefix parsing.
pub fn OverrideMatcher::add_ignore(
  self : OverrideMatcher,
  pattern : StringView,
) -> Unit raise @glob.Refused {
  match compile_override_rule(pattern, true, self.case_insensitive) {
    Some(r) => self.rules.push(r)
    None => ()
  }
}

///|
/// Number of compiled override rules stored in this matcher.
pub fn OverrideMatcher::rule_count(self : OverrideMatcher) -> Int32 {
  self.rules.length()
}

///|
fn OverrideMatcher::eval_single(
  self : OverrideMatcher,
  candidate : String,
  is_dir : Bool,
) -> OverrideDecision {
  let mut verdict : OverrideDecision = Neutral
  for rule in self.rules {
    if rule.dir_only && !is_dir {
      continue
    }
    if rule.glob.matches(candidate) {
      verdict = if rule.is_ignore { Ignore } else { Whitelist }
    }
  }
  verdict
}

///|
/// Evaluate `path` against override rules (`Whitelist`, `Ignore`, or `Neutral`).
pub fn OverrideMatcher::decide(
  self : OverrideMatcher,
  path : StringView,
  is_dir~ : Bool = false,
) -> OverrideDecision {
  let norm = normalize_candidate(path)
  if norm == "" || self.rules.length() == 0 {
    return Neutral
  }
  let direct = self.eval_single(norm, is_dir)
  if direct != Neutral {
    return direct
  }
  let len = norm.length()
  for i in 0..<len {
    if norm[i] == '/' {
      let anc = norm[0:i].to_owned()
      if self.eval_single(anc, true) == Ignore {
        return Ignore
      }
    }
  }
  Neutral
}
