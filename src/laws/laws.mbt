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
