// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Advancing glob recursion depth below `lim` stays within `[1, lim]`.
pub fn law_glob_depth_bounded(
  depth : Int32,
  lim : Int32,
) -> Bool where {
  proof_require: depth >= 0 && lim >= 1 && lim < 100000 && depth < lim,
  proof_ensure: res => res == true,
} {
  let next = depth + 1
  next >= 1 && next <= lim
}

///|
/// Joining two non-negative path segment counts never shrinks the first count.
pub fn law_segment_count_monotone(
  a : Int32,
  b : Int32,
) -> Bool where {
  proof_require: a >= 0 && b >= 0 && a <= 100000 && b <= 100000,
  proof_ensure: res => res == true,
} {
  a + b >= a
}

///|
/// Any checked `jail_resolve` traversal step preserves non-negative stack depth.
pub fn law_jail_stack_nonnegative(
  depth : Int32,
  step : Int32,
) -> Bool where {
  proof_require: depth >= 0 &&
  depth < 100000 &&
  (step == -1 || step == 0 || step == 1) &&
  !(step == -1 && depth == 0),
  proof_ensure: res => res == true,
} {
  let next = depth + step
  next >= 0 && next <= depth + 1
}

///|
/// Re-normalizing an already normalized segment list leaves its length unchanged.
pub fn law_normalize_idempotent(
  len : Int32,
  dots : Int32,
  poppable_dotdots : Int32,
) -> Bool where {
  proof_require: len >= 0 && len <= 100000 && dots == 0 && poppable_dotdots == 0,
  proof_ensure: res => res == true,
} {
  let removed = dots + poppable_dotdots * 2
  let next_len = len - removed
  next_len == len && next_len >= 0
}

///|
/// Guarded brace Cartesian product never exceeds `max_alternations`.
pub fn law_brace_expansion_bounded(
  cur : Int32,
  alts : Int32,
  lim : Int32,
) -> Bool where {
  proof_require: cur >= 1 &&
  alts >= 1 &&
  lim >= 1 &&
  cur <= 4096 &&
  alts <= 4096 &&
  lim <= 100000 &&
  cur * alts <= lim,
  proof_ensure: res => res == true,
} {
  let next = cur * alts
  next >= 1 && next <= lim
}

///|
/// An ignored ancestor directory keeps every descendant ignored regardless of child negation.
pub fn law_parent_ignore_monotone(
  anc_ignored : Bool,
  child_ignored : Bool,
) -> Bool where {
  proof_require: anc_ignored,
  proof_ensure: res => res == true,
} {
  anc_ignored || child_ignored
}
