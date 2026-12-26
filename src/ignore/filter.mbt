// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Three-way path filtering outcome returned by `PathFilter` implementations.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) enum FilterVerdict {
  Allow // Explicitly admit the path (overrides lower-priority exclusions in `or_else`).
  Deny // Exclude the path and prune its subtree when `is_dir` is `true`.
  Neutral // No rule matched; defer to subsequent filters or default policy.
}

///|
pub impl Show for FilterVerdict with fn output(self, logger) {
  match self {
    Allow => logger.write_string("Allow")
    Deny => logger.write_string("Deny")
    Neutral => logger.write_string("Neutral")
  }
}

///|
/// Open path filtering contract shared by built-in matchers and user-defined filters.
pub(open) trait PathFilter {
  fn filter_path(Self, @path.FsPath, is_dir~ : Bool) -> FilterVerdict
}

///|
pub impl PathFilter for @glob.Glob with fn filter_path(self, path, is_dir~) {
  let _ = is_dir
  if self.matches(path.to_posix_string()) {
    Allow
  } else {
    Neutral
  }
}

///|
pub impl PathFilter for @glob.GlobSet with fn filter_path(self, path, is_dir~) {
  let _ = is_dir
  if self.matches(path.to_posix_string()) {
    Allow
  } else {
    Neutral
  }
}

///|
fn decision_to_verdict(dec : Decision) -> FilterVerdict {
  if dec.ignored {
    Deny
  } else if dec.negated {
    Allow
  } else {
    Neutral
  }
}

///|
pub impl PathFilter for IgnoreMatcher with fn filter_path(self, path, is_dir~) {
  decision_to_verdict(self.decide(path.to_posix_string(), is_dir~))
}

///|
pub impl PathFilter for IgnoreStack with fn filter_path(self, path, is_dir~) {
  decision_to_verdict(self.decide(path.to_posix_string(), is_dir~))
}

///|
pub impl PathFilter for OverrideMatcher with fn filter_path(self, path, is_dir~) {
  match self.decide(path.to_posix_string(), is_dir~) {
    Whitelist => Allow
    Ignore => Deny
    Neutral => Neutral
  }
}

///|
priv enum ChainStep {
  Leaf(&PathFilter)
  AndThen(FilterChain, &PathFilter)
  OrElse(FilterChain, &PathFilter)
}

///|
/// Composable Kleisli pipeline of `&PathFilter` stages combining `and_then` and `or_else`.
struct FilterChain {
  step : ChainStep
}

///|
/// Wrap a single `&PathFilter` as the start of a `FilterChain`.
pub fn FilterChain::of(filter : &PathFilter) -> FilterChain {
  { step: Leaf(filter), }
}

///|
/// Conjunction combinator: short-circuits on `Deny`; otherwise lets `next` veto with `Deny` or refine `Neutral`.
pub fn FilterChain::and_then(
  self : FilterChain,
  next : &PathFilter,
) -> FilterChain {
  { step: AndThen(self, next), }
}

///|
/// Priority fallback combinator: first decisive `Allow` or `Deny` wins; `Neutral` falls through to `next`.
pub fn FilterChain::or_else(
  self : FilterChain,
  next : &PathFilter,
) -> FilterChain {
  { step: OrElse(self, next), }
}

///|
/// Evaluate this `FilterChain` on `path` and `is_dir`.
pub fn FilterChain::eval(
  self : FilterChain,
  path : @path.FsPath,
  is_dir~ : Bool = false,
) -> FilterVerdict {
  match self.step {
    Leaf(f) => f.filter_path(path, is_dir~)
    AndThen(prev, next) =>
      match prev.eval(path, is_dir~) {
        Deny => Deny
        Allow =>
          match next.filter_path(path, is_dir~) {
            Deny => Deny
            Allow | Neutral => Allow
          }
        Neutral => next.filter_path(path, is_dir~)
      }
    OrElse(prev, next) =>
      match prev.eval(path, is_dir~) {
        Allow => Allow
        Deny => Deny
        Neutral => next.filter_path(path, is_dir~)
      }
  }
}

///|
pub impl PathFilter for FilterChain with fn filter_path(self, path, is_dir~) {
  self.eval(path, is_dir~)
}

///|
/// Traverse a virtual directory tree without filesystem I/O, pruning any
/// directory subtree for which `filter` returns `Deny` before invoking `list_children`.
pub fn[N] walk_virtual(
  root : @path.FsPath,
  list_children : (@path.FsPath) -> Array[(String, Bool, N)],
  filter : &PathFilter,
) -> Iter[(@path.FsPath, N)] {
  let norm_root = root.normalize()
  let stack : Array[(@path.FsPath, Bool, N)] = []
  let mut started = false
  let mut pending_expand : @path.FsPath? = None
  let push_children = fn(dir : @path.FsPath) -> Unit {
    let children = list_children(dir)
    let mut i = children.length() - 1
    while i >= 0 {
      let (name, is_dir, payload) = children[i]
      let child_rel_opt = Some(@path.FsPath::parse(name, flavor=dir.flavor())) catch {
        _ => None
      }
      match child_rel_opt {
        Some(child_rel) =>
          stack.push((dir.join(child_rel).normalize(), is_dir, payload))
        None => ()
      }
      i = i - 1
    }
  }
  Iter(() => {
    if !started {
      started = true
      push_children(norm_root)
    }
    match pending_expand {
      Some(dir) => {
        pending_expand = None
        push_children(dir)
      }
      None => ()
    }
    while stack.length() > 0 {
      match stack.pop() {
        Some((entry_path, is_dir, payload)) => {
          let verdict = filter.filter_path(entry_path, is_dir~)
          if verdict == Deny {
            continue
          }
          if is_dir {
            pending_expand = Some(entry_path)
          }
          return Some((entry_path, payload))
        }
        None => break
      }
    }
    None
  })
}
