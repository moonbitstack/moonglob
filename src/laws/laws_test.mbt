// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "all six formal laws hold on concrete boundary inputs" {
  assert_true(@laws.law_glob_depth_bounded(0, 64))
  assert_true(@laws.law_glob_depth_bounded(63, 64))
  assert_true(@laws.law_segment_count_monotone(2, 5))
  assert_true(@laws.law_jail_stack_nonnegative(0, 0))
  assert_true(@laws.law_jail_stack_nonnegative(0, 1))
  assert_true(@laws.law_jail_stack_nonnegative(1, -1))
  assert_true(@laws.law_normalize_idempotent(7, 0, 0))
  assert_true(@laws.law_brace_expansion_bounded(16, 4, 64))
  assert_true(@laws.law_parent_ignore_monotone(true, false))
  assert_true(@laws.law_parent_ignore_monotone(true, true))
}
