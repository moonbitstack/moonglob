// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
pub using @path {
  type Flavor,
  type Root,
  type FsPath,
  normalize_path,
  join_path,
  jail_resolve,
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
pub using @glob {type Options, type Glob, type GlobSet, glob_match}

///|
pub using @ignore {type Decision, type IgnoreMatcher}
