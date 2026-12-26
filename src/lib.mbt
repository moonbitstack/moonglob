// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
pub using @path {
  type Flavor,
  type Root,
  type Component,
  type FsPath,
  type JailOptions,
  type Jail,
  type JailedPath,
  jail_options,
  normalize_path,
  join_path,
  jail_resolve,
  strip_prefix,
  normalize_slashes,
  is_safe_archive_entry,
}

///|
/// Replace or remove the file extension of `path` under `flavor`.
pub fn replace_ext(
  path : StringView,
  ext : StringView,
  flavor~ : @path.Flavor = Posix,
) -> String raise @path.Refused {
  @path.FsPath::parse(path, flavor~).with_ext(ext).to_native_string()
}

///|
pub using @glob {
  type Options,
  type Diagnostic,
  type Glob,
  type GlobCaptures,
  type GlobSet,
  type GlobSetBuilder,
  type TaggedGlobSet,
  options,
  glob_match,
  has_glob_meta,
}

///|
pub using @ignore {
  type Decision,
  type IgnoreMatcher,
  type FilterVerdict,
  trait PathFilter,
  type FilterChain,
  type IgnoreStack,
  type OverrideDecision,
  type OverrideMatcher,
  walk_virtual,
}
