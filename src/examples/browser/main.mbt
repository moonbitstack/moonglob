// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn object_of(entries : Array[(String, Json)]) -> Json {
  let map : Map[String, Json] = Map([])
  for entry in entries {
    map[entry.0] = entry.1
  }
  Json::object(map)
}

///|
fn flavor_of(name : String) -> @path.Flavor {
  if name == "windows" {
    Windows
  } else {
    Posix
  }
}

///|
fn root_json(root : @path.Root) -> Json {
  match root {
    None =>
      object_of([
        ("kind", Json::string("none")),
        ("label", Json::string("relative")),
      ])
    PosixRoot =>
      object_of([("kind", Json::string("posix")), ("label", Json::string("/"))])
    Drive(c) =>
      object_of([
        ("kind", Json::string("drive")),
        ("label", Json::string("\{c}:\\")),
        ("drive", Json::string(c.to_string())),
      ])
    Unc(server~, share~) =>
      object_of([
        ("kind", Json::string("unc")),
        ("label", Json::string("\\\\\{server}\\\{share}")),
        ("server", Json::string(server)),
        ("share", Json::string(share)),
      ])
  }
}

///|
fn path_error_json(err : @path.Refused) -> Json {
  let (variant, detail) = match err {
    NullByte(idx) => ("NullByte", "NUL byte at code-unit index \{idx}")
    SandboxEscape(msg) => ("SandboxEscape", msg)
    InvalidPath(msg) => ("InvalidPath", msg)
  }
  object_of([
    ("ok", Json::boolean(false)),
    ("error", Json::string(variant)),
    ("detail", Json::string(detail)),
  ])
}

///|
fn glob_error_json(err : @glob.Refused) -> Json {
  let (variant, detail) = match err {
    UnclosedClass(idx) => ("UnclosedClass", "unclosed '[' at index \{idx}")
    UnclosedAlternation(idx) =>
      ("UnclosedAlternation", "unclosed '{' at index \{idx}")
    InvalidRange(msg) => ("InvalidRange", "inverted range \{msg}")
    EmptyPattern => ("EmptyPattern", "pattern is empty")
    InvalidRegex(msg) => ("InvalidRegex", msg)
    Exceeded(limit~, got~) =>
      ("Exceeded", "brace expansion produced \{got} branches (limit \{limit})")
  }
  object_of([
    ("ok", Json::boolean(false)),
    ("error", Json::string(variant)),
    ("detail", Json::string(detail)),
  ])
}

///|
/// Parse `raw` under `flavor` and report its structural decomposition.
#export_name("inspect_path")
pub fn inspect_path(raw : String, flavor : String) -> String {
  let target = flavor_of(flavor)
  let payload = try {
    let p = @path.FsPath::parse(raw, flavor=target)
    let n = p.normalize()
    let parent = match n.parent() {
      Some(par) => Json::string(par.to_native_string())
      None => Json::null()
    }
    let segments : Array[Json] = []
    for seg in n.segments() {
      segments.push(Json::string(seg))
    }
    object_of([
      ("ok", Json::boolean(true)),
      ("flavor", Json::string(flavor)),
      ("raw", Json::string(raw)),
      ("normalized", Json::string(n.to_native_string())),
      ("posix", Json::string(n.to_posix_string())),
      ("root", root_json(n.root())),
      ("is_abs", Json::boolean(n.is_abs())),
      ("trailing_sep", Json::boolean(n.has_trailing_sep())),
      ("segments", Json::array(segments)),
      ("parent", parent),
      ("basename", Json::string(n.basename())),
      ("stem", Json::string(n.stem())),
      ("ext", Json::string(n.ext())),
    ])
  } catch {
    err => path_error_json(err)
  }
  payload.stringify()
}

///|
/// Resolve `untrusted` inside `root`, refusing any escape above the sandbox.
#export_name("resolve_jail")
pub fn resolve_jail(
  root : String,
  untrusted : String,
  flavor : String,
) -> String {
  let target = flavor_of(flavor)
  let payload = try {
    let resolved = @path.jail_resolve(root, untrusted, flavor=target)
    object_of([
      ("ok", Json::boolean(true)),
      ("resolved", Json::string(resolved)),
    ])
  } catch {
    err => path_error_json(err)
  }
  payload.stringify()
}

///|
/// Join `base` and `child` then normalize under `flavor`.
#export_name("join_path")
pub fn join_path(base : String, child : String, flavor : String) -> String {
  let target = flavor_of(flavor)
  let payload = try {
    let joined = @path.join_path(base, child, flavor=target)
    object_of([("ok", Json::boolean(true)), ("joined", Json::string(joined))])
  } catch {
    err => path_error_json(err)
  }
  payload.stringify()
}

///|
/// Compute `target` relative to `base` under `flavor`.
#export_name("relative_path")
pub fn relative_path(
  base : String,
  target_path : String,
  flavor : String,
) -> String {
  let target_flavor = flavor_of(flavor)
  let payload = try {
    let t = @path.FsPath::parse(target_path, flavor=target_flavor)
    let b = @path.FsPath::parse(base, flavor=target_flavor)
    let rel = t.relative_to(b)
    object_of([
      ("ok", Json::boolean(true)),
      ("relative", Json::string(rel.to_native_string())),
    ])
  } catch {
    err => path_error_json(err)
  }
  payload.stringify()
}

///|
/// Compile one glob and test it against `candidate`, returning the lowered regex source.
#export_name("glob_probe")
pub fn glob_probe(
  pattern : String,
  candidate : String,
  case_insensitive : Bool,
  dot : Bool,
  literal_separator : Bool,
) -> String {
  let opts = @glob.Options::resolve(case_insensitive~, dot~, literal_separator~)
  let payload = try {
    let g = @glob.Glob::compile(pattern, options=opts)
    object_of([
      ("ok", Json::boolean(true)),
      ("matched", Json::boolean(g.matches(candidate))),
      ("regex", Json::string(g.regex_source())),
      ("pattern", Json::string(g.pattern())),
    ])
  } catch {
    err => glob_error_json(err)
  }
  payload.stringify()
}

///|
/// Compile a newline-separated set of globs and report every matching rule index.
#export_name("globset_probe")
pub fn globset_probe(
  patterns_text : String,
  candidate : String,
  case_insensitive : Bool,
  dot : Bool,
  literal_separator : Bool,
) -> String {
  let opts = @glob.Options::resolve(case_insensitive~, dot~, literal_separator~)
  let payload = try {
    let lines : Array[String] = []
    for raw_line in patterns_text.split("\n") {
      let line = raw_line.to_owned()
      let trimmed = if line.has_suffix("\r") {
        line[0:line.length() - 1].to_owned()
      } else {
        line
      }
      if trimmed != "" {
        lines.push(trimmed)
      }
    }
    let set = @glob.GlobSet::compile(lines[:], options=opts)
    let indices : Array[Json] = []
    for idx in set.matching_indices(candidate) {
      indices.push(Json::number(idx.to_double()))
    }
    object_of([
      ("ok", Json::boolean(true)),
      ("length", Json::number(set.length().to_double())),
      ("matched", Json::boolean(set.matches(candidate))),
      ("indices", Json::array(indices)),
    ])
  } catch {
    err => glob_error_json(err)
  }
  payload.stringify()
}

///|
/// Evaluate `candidate` against newline-separated `.gitignore` rules.
#export_name("ignore_probe")
pub fn ignore_probe(
  rules : String,
  candidate : String,
  is_dir : Bool,
  case_insensitive : Bool,
) -> String {
  let payload = try {
    let matcher = @ignore.IgnoreMatcher::parse(rules, case_insensitive~)
    let decision = matcher.decide(candidate, is_dir~)
    let matched_line = match decision.matched_line {
      Some(n) => Json::number(n.to_double())
      None => Json::null()
    }
    object_of([
      ("ok", Json::boolean(true)),
      ("ignored", Json::boolean(decision.ignored)),
      ("matched_line", matched_line),
      ("negated", Json::boolean(decision.negated)),
      ("rule_count", Json::number(matcher.rule_count().to_double())),
    ])
  } catch {
    err => glob_error_json(err)
  }
  payload.stringify()
}
