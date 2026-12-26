// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct BucketGroup {
  exact : Map[String, Array[Int32]]
  ext_nodot : Map[String, Array[Int32]]
  ext_dot : Map[String, Array[Int32]]
  base_nodot : Map[String, Array[Int32]]
  base_dot : Map[String, Array[Int32]]
  prefix_nodot : Map[String, Array[Int32]]
  prefix_dot : Map[String, Array[Int32]]
  union_re : @rset.RegexSet?
  union_ids : Array[Int32]
}

///|
priv struct BucketBuilder {
  exact : Map[String, Array[Int32]]
  ext_nodot : Map[String, Array[Int32]]
  ext_dot : Map[String, Array[Int32]]
  base_nodot : Map[String, Array[Int32]]
  base_dot : Map[String, Array[Int32]]
  prefix_nodot : Map[String, Array[Int32]]
  prefix_dot : Map[String, Array[Int32]]
  union_srcs : Array[String]
  union_ids : Array[Int32]
}

///|
fn BucketBuilder::new() -> BucketBuilder {
  {
    exact: Map([]),
    ext_nodot: Map([]),
    ext_dot: Map([]),
    base_nodot: Map([]),
    base_dot: Map([]),
    prefix_nodot: Map([]),
    prefix_dot: Map([]),
    union_srcs: [],
    union_ids: [],
  }
}

///|
fn push_bucket(
  table : Map[String, Array[Int32]],
  key : String,
  id : Int32,
) -> Unit {
  match table.get(key) {
    Some(arr) => arr.push(id)
    None => table[key] = [id]
  }
}

///|
fn is_plain_literal_segment(s : String) -> Bool {
  if s == "" {
    return false
  }
  for ch in s {
    if ch == '/' ||
      ch == '\\' ||
      ch == '*' ||
      ch == '?' ||
      ch == '[' ||
      ch == '{' ||
      ch == '}' {
      return false
    }
  }
  true
}

///|
fn is_plain_prefix(s : String) -> Bool {
  if s == "" || s.has_suffix("/") {
    return false
  }
  for ch in s {
    if ch == '\\' ||
      ch == '*' ||
      ch == '?' ||
      ch == '[' ||
      ch == '{' ||
      ch == '}' {
      return false
    }
  }
  true
}

///|
fn BucketBuilder::classify(self : BucketBuilder, id : Int32, g : Glob) -> Unit {
  let raw = g.raw
  let key_of = fn(s : String) -> String {
    if g.opts.case_insensitive {
      @moonucd.fold(s)
    } else {
      s
    }
  }
  if g.opts.literal_separator {
    if !has_glob_meta(raw) {
      push_bucket(self.exact, key_of(unescape_static_seg(raw)), id)
      return
    }
    if raw.has_prefix("**/*.") && raw.length() > 5 {
      let ext = raw[5:raw.length()].to_owned()
      if is_plain_literal_segment(ext) && !ext.contains(".") {
        let target = if g.opts.dot { self.ext_dot } else { self.ext_nodot }
        push_bucket(target, key_of(ext), id)
        return
      }
    }
    if raw.has_prefix("**/") && raw.length() > 3 {
      let base = raw[3:raw.length()].to_owned()
      if is_plain_literal_segment(base) {
        let target = if g.opts.dot { self.base_dot } else { self.base_nodot }
        push_bucket(target, key_of(base), id)
        return
      }
    }
    if raw.has_suffix("/**") && raw.length() > 3 {
      let pfx = raw[0:raw.length() - 3].to_owned()
      if is_plain_prefix(pfx) {
        let target = if g.opts.dot {
          self.prefix_dot
        } else {
          self.prefix_nodot
        }
        push_bucket(target, key_of(pfx), id)
        return
      }
    }
  }
  self.union_srcs.push(g.regex_src)
  self.union_ids.push(id)
}

///|
fn BucketBuilder::build(self : BucketBuilder) -> BucketGroup raise Refused {
  let union_re = if self.union_srcs.length() == 0 {
    None
  } else {
    let views : Array[StringView] = []
    for s in self.union_srcs {
      views.push(s[:])
    }
    let compiled = @rset.RegexSet::compile(views[:]) catch {
      err => raise InvalidRegex(err.to_string())
    }
    Some(compiled)
  }
  {
    exact: self.exact,
    ext_nodot: self.ext_nodot,
    ext_dot: self.ext_dot,
    base_nodot: self.base_nodot,
    base_dot: self.base_dot,
    prefix_nodot: self.prefix_nodot,
    prefix_dot: self.prefix_dot,
    union_re,
    union_ids: self.union_ids,
  }
}

///|
fn BucketGroup::is_empty(self : BucketGroup) -> Bool {
  self.exact.length() == 0 &&
  self.ext_nodot.length() == 0 &&
  self.ext_dot.length() == 0 &&
  self.base_nodot.length() == 0 &&
  self.base_dot.length() == 0 &&
  self.prefix_nodot.length() == 0 &&
  self.prefix_dot.length() == 0 &&
  self.union_ids.length() == 0
}

///|
priv struct CandidateMeta {
  all_nonempty : Bool
  no_hidden : Bool
  no_hidden_ancestors : Bool
  basename : String
  ext : String?
  slash_positions : Array[Int32]
  suffix_nonempty : Array[Bool]
  suffix_no_hidden : Array[Bool]
}

///|
fn analyze_candidate(text : String) -> CandidateMeta {
  let len = text.length()
  let slashes : Array[Int32] = []
  for i in 0..<len {
    if text[i] == '/' {
      slashes.push(i)
    }
  }
  let mut all_nonempty = len > 0
  let mut no_hidden = true
  let mut no_hidden_ancestors = true
  let mut seg_start = 0
  let num_slashes = slashes.length()
  for pos in slashes {
    if pos == seg_start {
      all_nonempty = false
    } else if text[seg_start] == '.' {
      no_hidden = false
      no_hidden_ancestors = false
    }
    seg_start = pos + 1
  }
  if seg_start >= len {
    all_nonempty = false
  } else if text[seg_start] == '.' {
    no_hidden = false
  }
  let basename = if seg_start <= len {
    text[seg_start:len].to_owned()
  } else {
    ""
  }
  let mut last_dot : Int32? = None
  for i in 0..<basename.length() {
    if basename[i] == '.' {
      last_dot = Some(i)
    }
  }
  let ext : String? = match last_dot {
    Some(d) =>
      if d + 1 < basename.length() {
        Some(basename[d + 1:basename.length()].to_owned())
      } else {
        None
      }
    None => None
  }
  let suffix_nonempty = Array::make(num_slashes, true)
  let suffix_no_hidden = Array::make(num_slashes, true)
  if num_slashes > 0 {
    let mut cur_nonempty = true
    let mut cur_no_hidden = true
    let mut k = num_slashes - 1
    while k >= 0 {
      let next_start = slashes[k] + 1
      let seg_end = if k + 1 < num_slashes { slashes[k + 1] } else { len }
      if k == num_slashes - 1 && next_start == len {
        cur_nonempty = true
        cur_no_hidden = true
      } else if next_start >= seg_end {
        cur_nonempty = false
      } else if text[next_start] == '.' {
        cur_no_hidden = false
      }
      suffix_nonempty[k] = cur_nonempty
      suffix_no_hidden[k] = cur_no_hidden
      k = k - 1
    }
  }
  {
    all_nonempty,
    no_hidden,
    no_hidden_ancestors,
    basename,
    ext,
    slash_positions: slashes,
    suffix_nonempty,
    suffix_no_hidden,
  }
}

///|
fn BucketGroup::probe_any(self : BucketGroup, text : String) -> Bool {
  if self.is_empty() {
    return false
  }
  if self.exact.contains(text) {
    return true
  }
  let meta = analyze_candidate(text)
  if meta.all_nonempty {
    match meta.ext {
      Some(ext) =>
        if self.ext_dot.contains(ext) ||
          (meta.no_hidden && self.ext_nodot.contains(ext)) {
          return true
        }
      None => ()
    }
    if self.base_dot.contains(meta.basename) ||
      (meta.no_hidden_ancestors && self.base_nodot.contains(meta.basename)) {
      return true
    }
  }
  if self.prefix_dot.length() > 0 || self.prefix_nodot.length() > 0 {
    for idx, pos in meta.slash_positions {
      if meta.suffix_nonempty[idx] {
        let pfx = text[0:pos].to_owned()
        if self.prefix_dot.contains(pfx) ||
          (meta.suffix_no_hidden[idx] && self.prefix_nodot.contains(pfx)) {
          return true
        }
      }
    }
  }
  match self.union_re {
    Some(re) => re.is_full_match(text) catch { _ => false }
    None => false
  }
}

///|
fn mark_bucket(
  table : Map[String, Array[Int32]],
  key : String,
  hits : Array[Bool],
) -> Unit {
  match table.get(key) {
    Some(arr) =>
      for id in arr {
        hits[id] = true
      }
    None => ()
  }
}

///|
fn BucketGroup::probe_hits(
  self : BucketGroup,
  text : String,
  hits : Array[Bool],
) -> Unit {
  if self.is_empty() {
    return
  }
  mark_bucket(self.exact, text, hits)
  let meta = analyze_candidate(text)
  if meta.all_nonempty {
    match meta.ext {
      Some(ext) => {
        mark_bucket(self.ext_dot, ext, hits)
        if meta.no_hidden {
          mark_bucket(self.ext_nodot, ext, hits)
        }
      }
      None => ()
    }
    mark_bucket(self.base_dot, meta.basename, hits)
    if meta.no_hidden_ancestors {
      mark_bucket(self.base_nodot, meta.basename, hits)
    }
  }
  if self.prefix_dot.length() > 0 || self.prefix_nodot.length() > 0 {
    for idx, pos in meta.slash_positions {
      if meta.suffix_nonempty[idx] {
        let pfx = text[0:pos].to_owned()
        mark_bucket(self.prefix_dot, pfx, hits)
        if meta.suffix_no_hidden[idx] {
          mark_bucket(self.prefix_nodot, pfx, hits)
        }
      }
    }
  }
  match self.union_re {
    Some(re) => {
      let m = re.full_matches(text) catch { _ => return }
      for local_idx in m.iter() {
        hits[self.union_ids[local_idx]] = true
      }
    }
    None => ()
  }
}
