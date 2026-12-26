// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Lexically collapse `.` and `..` segments while clamping anchored roots.
pub fn FsPath::normalize(self : FsPath) -> FsPath {
  let out : Array[String] = []
  let anchored = self.root_val != None
  for seg in self.segs {
    if seg == "" || seg == "." {
      continue
    }
    if seg == ".." {
      if out.length() > 0 && out[out.length() - 1] != ".." {
        let _ = out.pop()
      } else if !anchored {
        out.push("..")
      }
    } else {
      out.push(seg)
    }
  }
  {
    flavor_val: self.flavor_val,
    root_val: self.root_val,
    segs: out,
    trailing_sep: self.trailing_sep && out.length() > 0,
  }
}

///|
/// Join `other` onto `self`; an anchored `other` replaces `self`.
pub fn FsPath::join(self : FsPath, other : FsPath) -> FsPath {
  if other.root_val != None {
    return {
      flavor_val: self.flavor_val,
      root_val: other.root_val,
      segs: other.segs.copy(),
      trailing_sep: other.trailing_sep,
    }
  }
  let combined = self.segs.copy()
  for seg in other.segs {
    combined.push(seg)
  }
  {
    flavor_val: self.flavor_val,
    root_val: self.root_val,
    segs: combined,
    trailing_sep: if other.segs.length() > 0 {
      other.trailing_sep
    } else {
      self.trailing_sep || other.trailing_sep
    },
  }
}

///|
/// Compute a relative path leading from normalized `base` to normalized `self`.
pub fn FsPath::relative_to(
  self : FsPath,
  base : FsPath,
) -> FsPath raise Refused {
  if self.flavor_val != base.flavor_val {
    raise InvalidPath("cannot diff paths with different flavors")
  }
  let target = self.normalize()
  let origin = base.normalize()
  if target.root_val != origin.root_val {
    raise InvalidPath("cannot express path relative to a different root")
  }
  let mut common = 0
  let max_common = if target.segs.length() < origin.segs.length() {
    target.segs.length()
  } else {
    origin.segs.length()
  }
  while common < max_common && target.segs[common] == origin.segs[common] {
    common = common + 1
  }
  let rel : Array[String] = []
  for i in common..<origin.segs.length() {
    if origin.segs[i] == ".." {
      raise InvalidPath("cannot invert unanchored '..' in base path")
    }
    rel.push("..")
  }
  for i in common..<target.segs.length() {
    rel.push(target.segs[i])
  }
  {
    flavor_val: self.flavor_val,
    root_val: None,
    segs: rel,
    trailing_sep: false,
  }
}

///|
/// Return the parent directory if one exists above the current root.
pub fn FsPath::parent(self : FsPath) -> FsPath? {
  let norm = self.normalize()
  if norm.segs.length() == 0 {
    return None
  }
  let parent_segs = norm.segs[0:norm.segs.length() - 1].to_owned()
  Some({
    flavor_val: norm.flavor_val,
    root_val: norm.root_val,
    segs: parent_segs,
    trailing_sep: false,
  })
}

///|
/// Lazily iterate over `self.normalize()` and each successive `parent()` up to the root.
pub fn FsPath::ancestors(self : FsPath) -> Iter[FsPath] {
  let mut cur : FsPath? = Some(self.normalize())
  Iter(() => {
    match cur {
      Some(p) => {
        cur = p.parent()
        Some(p)
      }
      None => None
    }
  })
}

///|
/// Lazily iterate over structural `Component` values (optional root followed by segments).
pub fn FsPath::components(self : FsPath) -> Iter[Component] {
  let has_root = self.root_val != None
  let mut idx : Int32 = if has_root { -1 } else { 0 }
  let len = self.segs.length()
  Iter(() => {
    if idx == -1 {
      idx = 0
      return Some(RootDir(self.root_val))
    }
    if idx < len {
      let seg = self.segs[idx]
      idx = idx + 1
      match seg {
        "." => Some(CurDir)
        ".." => Some(ParentDir)
        _ => Some(Normal(seg))
      }
    } else {
      None
    }
  })
}

///|
/// Structural segment-wise prefix check (`self` begins with normalized `base`).
pub fn FsPath::starts_with(self : FsPath, base : FsPath) -> Bool {
  let a = self.normalize()
  let b = base.normalize()
  if a.flavor_val != b.flavor_val || a.root_val != b.root_val {
    return false
  }
  if b.segs.length() > a.segs.length() {
    return false
  }
  for i in 0..<b.segs.length() {
    if a.segs[i] != b.segs[i] {
      return false
    }
  }
  true
}

///|
/// Strip normalized `base` from normalized `self`, returning the relative remainder.
pub fn FsPath::strip_prefix(self : FsPath, base : FsPath) -> FsPath? {
  let a = self.normalize()
  let b = base.normalize()
  if !a.starts_with(b) {
    return None
  }
  let rem = a.segs[b.segs.length():a.segs.length()].to_owned()
  Some({
    flavor_val: a.flavor_val,
    root_val: None,
    segs: rem,
    trailing_sep: a.trailing_sep && rem.length() > 0,
  })
}

///|
/// Deepest normalized prefix shared by `self` and `other` when flavor and root match.
pub fn FsPath::common_prefix(self : FsPath, other : FsPath) -> FsPath? {
  let a = self.normalize()
  let b = other.normalize()
  if a.flavor_val != b.flavor_val || a.root_val != b.root_val {
    return None
  }
  let limit = if a.segs.length() < b.segs.length() {
    a.segs.length()
  } else {
    b.segs.length()
  }
  let mut common = 0
  while common < limit && a.segs[common] == b.segs[common] {
    common = common + 1
  }
  Some({
    flavor_val: a.flavor_val,
    root_val: a.root_val,
    segs: a.segs[0:common].to_owned(),
    trailing_sep: false,
  })
}

///|
/// Structural segment-wise suffix check (`self` ends with normalized `child`).
pub fn FsPath::ends_with(self : FsPath, child : FsPath) -> Bool {
  let a = self.normalize()
  let b = child.normalize()
  if a.flavor_val != b.flavor_val {
    return false
  }
  if b.root_val != None {
    return a.root_val == b.root_val && a.segs == b.segs
  }
  if b.segs.length() > a.segs.length() {
    return false
  }
  let offset = a.segs.length() - b.segs.length()
  for i in 0..<b.segs.length() {
    if a.segs[offset + i] != b.segs[i] {
      return false
    }
  }
  true
}

///|
/// Whether the path has an anchored root (`PosixRoot`, `Drive`, or `Unc`).
pub fn FsPath::is_abs(self : FsPath) -> Bool {
  self.root_val != None
}

///|
/// Whether the original input terminated with a separator after segments.
pub fn FsPath::has_trailing_sep(self : FsPath) -> Bool {
  self.trailing_sep
}

///|
/// Immutable view of path segments.
pub fn FsPath::segments(self : FsPath) -> ArrayView[String] {
  self.segs[:]
}

///|
/// Return the path segment at `index` (supports `path[i]` indexing).
#alias("_[_]")
pub fn FsPath::at(self : FsPath, index : Int32) -> String {
  self.segs[index]
}

///|
/// Path root kind.
pub fn FsPath::root(self : FsPath) -> Root {
  self.root_val
}

///|
/// Path flavor.
pub fn FsPath::flavor(self : FsPath) -> Flavor {
  self.flavor_val
}

///|
/// Normalize a raw path string lexically under `flavor`.
pub fn normalize_path(
  raw : StringView,
  flavor~ : Flavor = Posix,
) -> String raise Refused {
  FsPath::parse(raw, flavor~).normalize().to_native_string()
}

///|
/// Join `base` and `child` and normalize the resulting path.
pub fn join_path(
  base : StringView,
  child : StringView,
  flavor~ : Flavor = Posix,
) -> String raise Refused {
  let b = FsPath::parse(base, flavor~)
  let c = FsPath::parse(child, flavor~)
  b.join(c).normalize().to_native_string()
}

///|
/// Strip normalized `base` prefix from `path` under `flavor`, returning `None` if `path` is outside `base`.
pub fn strip_prefix(
  path : StringView,
  base : StringView,
  flavor~ : Flavor = Posix,
) -> String? raise Refused {
  let p = FsPath::parse(path, flavor~)
  let b = FsPath::parse(base, flavor~)
  match p.strip_prefix(b) {
    Some(rel) => Some(rel.to_native_string())
    None => None
  }
}
