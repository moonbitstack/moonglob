// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Set of compiled globs matched independently over candidate paths.
///
/// Patterns are partitioned into literal, extension, basename, and static-prefix
/// hash buckets alongside a single-pass union finite automaton (`@moonregex/set`).
struct GlobSet {
  count : Int32
  cs : BucketGroup
  ci : BucketGroup
  combinators : Array[(Int32, Glob)]
}

///|
/// Incremental builder for compiling heterogeneous `Glob` matchers into one `GlobSet`.
struct GlobSetBuilder {
  globs : Array[Glob]
}

///|
/// Create an empty `GlobSetBuilder`.
pub fn GlobSetBuilder::new() -> GlobSetBuilder {
  { globs: [], }
}

///|
/// Append a pre-compiled `Glob` to this builder and return `self` for chaining.
pub fn GlobSetBuilder::add(
  self : GlobSetBuilder,
  glob : Glob,
) -> GlobSetBuilder {
  self.globs.push(glob)
  self
}

///|
/// Compile `pattern` with `options`, append it to this builder, and return `self`.
pub fn GlobSetBuilder::add_pattern(
  self : GlobSetBuilder,
  pattern : StringView,
  options~ : Options = Options::default(),
) -> GlobSetBuilder raise Refused {
  self.globs.push(Glob::compile(pattern, options~))
  self
}

///|
/// Number of patterns currently queued in this builder.
pub fn GlobSetBuilder::length(self : GlobSetBuilder) -> Int32 {
  self.globs.length()
}

///|
fn build_globset_from_globs(globs : Array[Glob]) -> GlobSet raise Refused {
  let cs_b = BucketBuilder::new()
  let ci_b = BucketBuilder::new()
  let combinators : Array[(Int32, Glob)] = []
  for id, g in globs {
    match g.kind {
      Single(_) =>
        if g.opts.case_insensitive {
          ci_b.classify(id, g)
        } else {
          cs_b.classify(id, g)
        }
      _ => combinators.push((id, g))
    }
  }
  { count: globs.length(), cs: cs_b.build(), ci: ci_b.build(), combinators, }
}

///|
/// Finalize all queued patterns into a prefiltered, single-pass `GlobSet`.
pub fn GlobSetBuilder::build(self : GlobSetBuilder) -> GlobSet raise Refused {
  build_globset_from_globs(self.globs)
}

///|
/// Return a fresh `GlobSetBuilder`.
pub fn GlobSet::builder() -> GlobSetBuilder {
  GlobSetBuilder::new()
}

///|
/// Construct an empty `GlobSet` matching no candidates.
pub fn GlobSet::empty() -> GlobSet {
  build_globset_from_globs([]) catch {
    _ => abort("unreachable")
  }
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
  build_globset_from_globs(globs)
}

///|
/// Whether any pattern in the set matches `candidate`.
pub fn GlobSet::matches(self : GlobSet, candidate : StringView) -> Bool {
  if self.count == 0 {
    return false
  }
  let norm = normalize_seps(candidate)
  if self.cs.probe_any(norm) {
    return true
  }
  if !self.ci.is_empty() && self.ci.probe_any(@moonucd.fold(norm)) {
    return true
  }
  for pair in self.combinators {
    if pair.1.matches(candidate) {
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
  if self.count == 0 {
    return []
  }
  let norm = normalize_seps(candidate)
  let flags = Array::make(self.count, false)
  self.cs.probe_hits(norm, flags)
  if !self.ci.is_empty() {
    self.ci.probe_hits(@moonucd.fold(norm), flags)
  }
  for pair in self.combinators {
    if pair.1.matches(candidate) {
      flags[pair.0] = true
    }
  }
  let out : Array[Int32] = []
  for i, hit in flags {
    if hit {
      out.push(i)
    }
  }
  out
}

///|
/// Whether every pattern in the set matches `candidate`.
pub fn GlobSet::matches_all(self : GlobSet, candidate : StringView) -> Bool {
  if self.count == 0 {
    return true
  }
  self.matching_indices(candidate).length() == self.count
}

///|
/// Number of patterns inside the set.
pub fn GlobSet::length(self : GlobSet) -> Int32 {
  self.count
}

///|
/// Whether the set contains zero patterns.
pub fn GlobSet::is_empty(self : GlobSet) -> Bool {
  self.count == 0
}

///|
/// Single-pass `GlobSet` associating each registered pattern with a caller-defined payload tag.
struct TaggedGlobSet[T] {
  globs : Array[Glob]
  tags : Array[T]
  mut compiled : GlobSet?
}

///|
/// Create an empty `TaggedGlobSet`.
pub fn[T] TaggedGlobSet::new() -> TaggedGlobSet[T] {
  { globs: [], tags: [], compiled: None, }
}

///|
/// Register a compiled `glob` associated with payload `tag`.
pub fn[T] TaggedGlobSet::add_tagged(
  self : TaggedGlobSet[T],
  glob : Glob,
  tag : T,
) -> Unit {
  self.globs.push(glob)
  self.tags.push(tag)
  self.compiled = None
}

///|
/// Compile `pattern` with `options` and register it with payload `tag`.
pub fn[T] TaggedGlobSet::add_pattern(
  self : TaggedGlobSet[T],
  pattern : StringView,
  tag : T,
  options~ : Options = Options::default(),
) -> Unit raise Refused {
  self.add_tagged(Glob::compile(pattern, options~), tag)
}

///|
/// Number of tagged rules registered in this set.
pub fn[T] TaggedGlobSet::length(self : TaggedGlobSet[T]) -> Int32 {
  self.tags.length()
}

///|
fn[T] TaggedGlobSet::ensure_set(self : TaggedGlobSet[T]) -> GlobSet? {
  match self.compiled {
    Some(s) => Some(s)
    None => {
      let built = Some(build_globset_from_globs(self.globs)) catch { _ => None }
      self.compiled = built
      built
    }
  }
}

///|
/// Whether any registered glob matches `candidate`.
pub fn[T] TaggedGlobSet::matches(
  self : TaggedGlobSet[T],
  candidate : StringView,
) -> Bool {
  match self.ensure_set() {
    Some(s) => s.matches(candidate)
    None => {
      for g in self.globs {
        if g.matches(candidate) {
          return true
        }
      }
      false
    }
  }
}

///|
/// Return sorted indices of all registered globs matching `candidate`.
pub fn[T] TaggedGlobSet::matching_indices(
  self : TaggedGlobSet[T],
  candidate : StringView,
) -> Array[Int32] {
  match self.ensure_set() {
    Some(s) => s.matching_indices(candidate)
    None => {
      let hits : Array[Int32] = []
      for i, g in self.globs {
        if g.matches(candidate) {
          hits.push(i)
        }
      }
      hits
    }
  }
}

///|
/// Return all tags whose associated glob matched `candidate`, in registration order.
pub fn[T] TaggedGlobSet::matching_tags(
  self : TaggedGlobSet[T],
  candidate : StringView,
) -> ArrayView[T] {
  let indices = self.matching_indices(candidate)
  let out : Array[T] = []
  for idx in indices {
    out.push(self.tags[idx])
  }
  out[:]
}
