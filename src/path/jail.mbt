// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Security and portability knobs for lexical sandbox resolution.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) struct JailOptions {
  max_depth : Int32 // Maximum permitted segment depth inside the jail (`0` disables the cap).
  max_path_bytes : Int32 // Maximum UTF-8 byte length of the resolved relative path (`0` disables the cap).
  max_segment_bytes : Int32 // Maximum UTF-8 byte length of a single segment (`0` disables the cap).
  portable_windows_guard : Bool // Reject Windows device names, NTFS ADS colons, backslashes, and trailing dots/spaces even on Posix jails.
  unicode_nfc : Bool // Normalize segments to Unicode NFC via `@moonucd` before safety validation and output.
}

///|
/// Library preset for `JailOptions`: 128 depth, 4096 path bytes, 255 segment bytes,
/// portable Windows guard enabled, Unicode NFC off by default.
pub let jail_options : JailOptions = {
  max_depth: 128,
  max_path_bytes: 4096,
  max_segment_bytes: 255,
  portable_windows_guard: true,
  unicode_nfc: false,
}

///|
/// Default hardened `JailOptions` preset.
pub fn JailOptions::default() -> JailOptions {
  jail_options
}

///|
pub impl Default for JailOptions with fn default() -> JailOptions {
  jail_options
}

///|
pub impl @moonknob.Mergeable for JailOptions with fn merge_into(
  self,
  other,
  merge,
  prefix,
) {
  let key = fn(name : String) -> String {
    if prefix.length() == 0 {
      name
    } else {
      @moonknob.Merge::scoped_name(prefix, name)
    }
  }
  {
    max_depth: merge.pick(
      key("max_depth"),
      self.max_depth,
      Some(other.max_depth),
    ),
    max_path_bytes: merge.pick(
      key("max_path_bytes"),
      self.max_path_bytes,
      Some(other.max_path_bytes),
    ),
    max_segment_bytes: merge.pick(
      key("max_segment_bytes"),
      self.max_segment_bytes,
      Some(other.max_segment_bytes),
    ),
    portable_windows_guard: merge.pick(
      key("portable_windows_guard"),
      self.portable_windows_guard,
      Some(other.portable_windows_guard),
    ),
    unicode_nfc: merge.pick(
      key("unicode_nfc"),
      self.unicode_nfc,
      Some(other.unicode_nfc),
    ),
  }
}

///|
/// Resolve a `JailOptions` record through `@moonknob.Merge` (`Preset < Config < Flat`).
#callsite(autofill(loc))
pub fn JailOptions::resolve(
  config~ : JailOptions = jail_options,
  max_depth? : Int32,
  max_path_bytes? : Int32,
  max_segment_bytes? : Int32,
  portable_windows_guard? : Bool,
  unicode_nfc? : Bool,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[JailOptions] = Ignore,
  loc~ : SourceLoc,
) -> JailOptions {
  let m = @moonknob.Merge::new(wins)
  let merged : JailOptions = {
    max_depth: m.pick("max_depth", config.max_depth, max_depth),
    max_path_bytes: m.pick(
      "max_path_bytes",
      config.max_path_bytes,
      max_path_bytes,
    ),
    max_segment_bytes: m.pick(
      "max_segment_bytes",
      config.max_segment_bytes,
      max_segment_bytes,
    ),
    portable_windows_guard: m.pick(
      "portable_windows_guard",
      config.portable_windows_guard,
      portable_windows_guard,
    ),
    unicode_nfc: m.pick("unicode_nfc", config.unicode_nfc, unicode_nfc),
  }
  m.settle(
    clash,
    config,
    merged,
    "moonglob/path: jail_options and arguments",
    loc~,
  )
}

///|
/// Opaque lexical sandbox capability rooted at a trusted directory.
struct Jail {
  root_path : FsPath
  flavor_val : Flavor
  opts : JailOptions
}

///|
/// Unforgeable witness of an untrusted path verified to stay strictly within a `Jail`.
#derive(Eq, Compare, Hash, Debug)
struct JailedPath {
  rel : FsPath
  full : FsPath
}

///|
pub impl Show for JailedPath with fn output(self, logger) {
  logger.write_string(self.full.to_native_string())
}

///|
fn has_device_namespace_prefix(raw : StringView) -> Bool {
  if raw.length() < 4 {
    return false
  }
  let c0 = raw[0]
  let c1 = raw[1]
  let c2 = raw[2]
  let c3 = raw[3]
  (c0 == '\\' || c0 == '/') &&
  (c1 == '\\' || c1 == '/') &&
  (c2 == '?' || c2 == '.') &&
  (c3 == '\\' || c3 == '/')
}

///|
fn has_drive_root_prefix(raw : StringView) -> Bool {
  if raw.length() < 3 {
    return false
  }
  is_ascii_alpha(raw[0].to_int().unsafe_to_char()) &&
  raw[1] == ':' &&
  (raw[2] == '/' || raw[2] == '\\')
}

///|
/// Construct a lexical sandbox `Jail` rooted at `root` under `flavor` and `options`.
pub fn Jail::new(
  root : StringView,
  flavor~ : Flavor = Posix,
  options~ : JailOptions = jail_options,
) -> Jail raise Refused {
  let root_path = FsPath::parse(root, flavor~).normalize()
  { root_path, flavor_val: flavor, opts: options, }
}

///|
/// Construct a lexical sandbox `Jail` from an existing `FsPath`.
pub fn Jail::from_path(
  root : FsPath,
  options~ : JailOptions = jail_options,
) -> Jail {
  { root_path: root.normalize(), flavor_val: root.flavor_val, opts: options, }
}

///|
/// Normalized root path guarded by this `Jail`.
pub fn Jail::root(self : Jail) -> FsPath {
  self.root_path
}

///|
/// Active `JailOptions` enforced by this `Jail`.
pub fn Jail::options(self : Jail) -> JailOptions {
  self.opts
}

///|
/// Validate `untrusted` against this `Jail` and return an unforgeable `JailedPath`.
pub fn Jail::resolve(
  self : Jail,
  untrusted : StringView,
) -> JailedPath raise Refused {
  check_no_nul(untrusted)
  if has_device_namespace_prefix(untrusted) {
    raise SandboxEscape("device namespace prefix cannot enter sandbox")
  }
  let guard_win = self.flavor_val == Windows || self.opts.portable_windows_guard
  if guard_win && has_drive_root_prefix(untrusted) {
    raise SandboxEscape("drive prefix cannot enter sandbox")
  }
  if self.flavor_val == Posix && self.opts.portable_windows_guard {
    for ch in untrusted {
      if ch == '\\' {
        raise SandboxEscape(
          "backslash separator disallowed under portable Windows guard",
        )
      }
    }
  }
  let rel = FsPath::parse(untrusted, flavor=self.flavor_val)
  if rel.root_val != None {
    raise SandboxEscape("absolute path cannot enter sandbox")
  }
  // Check relative stack depth at every step so intermediate `..` cannot step outside
  // the jail root even if later segments re-enter (guards symlinked directory traversals).
  let rel_stack : Array[String] = []
  for raw_seg in rel.segs {
    let seg = if self.opts.unicode_nfc {
      @ucd_norm.normalize(@ucd_norm.NFC, raw_seg)
    } else {
      raw_seg
    }
    if seg == "" || seg == "." {
      continue
    }
    if seg == ".." {
      if rel_stack.length() == 0 {
        raise SandboxEscape("path escapes sandbox root via '..'")
      }
      let _ = rel_stack.pop()
    } else {
      if guard_win {
        validate_windows_segment(seg)
      }
      if self.opts.max_segment_bytes > 0 &&
        utf8_byte_len(seg) > self.opts.max_segment_bytes {
        raise InvalidPath("path segment exceeds max_segment_bytes")
      }
      rel_stack.push(seg)
      if self.opts.max_depth > 0 && rel_stack.length() > self.opts.max_depth {
        raise InvalidPath("path depth exceeds max_depth")
      }
    }
  }
  if self.opts.max_path_bytes > 0 {
    let mut total_bytes : Int32 = 0
    for i, seg in rel_stack {
      if i > 0 {
        total_bytes = total_bytes + 1
      }
      total_bytes = total_bytes + utf8_byte_len(seg)
    }
    if total_bytes > self.opts.max_path_bytes {
      raise InvalidPath("resolved path exceeds max_path_bytes")
    }
  }
  let rel_path : FsPath = {
    flavor_val: self.flavor_val,
    root_val: None,
    segs: rel_stack,
    trailing_sep: false,
  }
  let out = self.root_path.segs.copy()
  for seg in rel_stack {
    out.push(seg)
  }
  let full_path : FsPath = {
    flavor_val: self.flavor_val,
    root_val: self.root_path.root_val,
    segs: out,
    trailing_sep: false,
  }
  { rel: rel_path, full: full_path, }
}

///|
/// Verified path relative to the `Jail` root.
pub fn JailedPath::rel_path(self : JailedPath) -> FsPath {
  self.rel
}

///|
/// Verified full path anchored at the `Jail` root.
pub fn JailedPath::full_path(self : JailedPath) -> FsPath {
  self.full
}

///|
/// Render the verified full path using native separators for its flavor.
pub fn JailedPath::to_native_string(self : JailedPath) -> String {
  self.full.to_native_string()
}

///|
/// Render the verified full path using `/` separators.
pub fn JailedPath::to_posix_string(self : JailedPath) -> String {
  self.full.to_posix_string()
}

///|
/// Safely resolve `untrusted` inside `root` without allowing escape above the jail root,
/// absolute override, NUL bytes, or Windows reserved device names.
pub fn jail_resolve(
  root : StringView,
  untrusted : StringView,
  flavor~ : Flavor = Posix,
) -> String raise Refused {
  Jail::new(root, flavor~).resolve(untrusted).to_native_string()
}

///|
/// Check whether an archive entry path is safe to extract across POSIX and Windows targets.
pub fn is_safe_archive_entry(
  entry : StringView,
  options~ : JailOptions = jail_options,
) -> Bool {
  if entry.length() == 0 {
    return false
  }
  let enforced : JailOptions = { ..options, portable_windows_guard: true, }
  let jailed = Jail::new(".", flavor=Windows, options=enforced).resolve(entry) catch {
    _ => return false
  }
  jailed.rel_path().segments().length() > 0
}
