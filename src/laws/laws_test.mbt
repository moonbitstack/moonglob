// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "glob depth and segment laws" {
  assert_true(@laws.law_glob_depth_bounded(0, 64))
  assert_true(@laws.law_glob_depth_bounded(63, 64))
  assert_true(@laws.law_segment_count_monotone(2, 5))
}
