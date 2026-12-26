// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "Options::resolve Merge, full POSIX classes, and brace bomb Exceeded fuse" {
  let base = @glob.Options::resolve(dot=true, max_alternations=16)
  let resolved = @glob.Options::resolve(config=base, case_insensitive=true)
  assert_true(resolved.dot)
  assert_true(resolved.case_insensitive)
  assert_eq(resolved.max_alternations, 16)
  assert_true(resolved.literal_separator)

  let base_wins = @glob.Options::resolve(
    config=base,
    dot=false,
    wins=@moonknob.Wins::Base,
  )
  assert_true(base_wins.dot)

  // All 12 POSIX.1-2017 classes.
  assert_true(@glob.glob_match("[[:alnum:]]+", "A+"))
  assert_true(@glob.glob_match("[[:alpha:]]", "Z"))
  assert_false(@glob.glob_match("[[:alpha:]]", "9"))
  assert_true(@glob.glob_match("a[[:blank:]]b", "a\tb"))
  assert_true(@glob.glob_match("a[[:blank:]]b", "a b"))
  assert_false(@glob.glob_match("a[[:blank:]]b", "a\nb"))
  assert_true(@glob.glob_match("x[[:cntrl:]]y", "x\u{07}y"))
  assert_true(@glob.glob_match("[[:graph:]]", "!"))
  assert_false(@glob.glob_match("[[:graph:]]", " "))
  assert_true(@glob.glob_match("[[:print:]]", " "))
  assert_true(@glob.glob_match("[[:punct:]]", "!"))
  assert_false(@glob.glob_match("[[:punct:]]", "a"))
  assert_true(@glob.glob_match("[[:lower:]]", "m"))
  assert_false(@glob.glob_match("[[:lower:]]", "M"))
  assert_true(@glob.glob_match("[[:upper:]]", "M"))
  assert_true(@glob.glob_match("[[:space:]]", "\t"))
  assert_true(@glob.glob_match("[[:xdigit:]]", "f"))
  assert_true(@glob.glob_match("[[:alpha:]][[:digit:]]{a,b}", "z9b"))

  // Brace explosion `{a,b}^20` (1,048,576 branches) trips Exceeded immediately.
  let sb = StringBuilder()
  for _ in 0..<20 {
    sb.write_string("{a,b}")
  }
  let bomb_pat = sb.to_string()
  let tripped = try {
    let _ = @glob.Glob::compile(bomb_pat)
    false
  } catch {
    @glob.Exceeded(limit~, got~) => limit == 4096 && got > 4096
    _ => false
  }
  assert_true(tripped)

  // Tight custom cap trips on 16 > 8.
  let tight_tripped = try {
    let _ = @glob.Glob::compile(
      "{a,b}{c,d}{e,f}{g,h}",
      options=@glob.Options::resolve(max_alternations=8),
    )
    false
  } catch {
    @glob.Exceeded(limit~, got~) => limit == 8 && got == 16
    _ => false
  }
  assert_true(tight_tripped)
}

///|
test "Glob::captures extracts wildcard slices and expands templates" {
  let g = @glob.Glob::compile("src/**/test_*.mbt")
  let caps = g.captures("src/a/b/test_foo.mbt").unwrap()
  assert_eq(caps.length(), 3)
  assert_eq(caps[0], "src/a/b/test_foo.mbt")
  assert_eq(caps[1], "a/b")
  assert_eq(caps[2], "foo")
  assert_eq(caps.expand("out/$1/$2.mjs"), "out/a/b/foo.mjs")
  assert_eq(caps.expand("out/${1}_${2}_$$.mjs"), "out/a/b_foo_$.mjs")

  // Zero-directory match for `**` yields empty `$1`.
  let flat = g.captures("src/test_bar.mbt").unwrap()
  assert_eq(flat[1], "")
  assert_eq(flat[2], "bar")

  // Hidden directory is rejected before capture extraction.
  assert_true(g.captures("src/.hidden/test_foo.mbt") is None)

  // Brace alternation, character class, and single-char `?` captures.
  let multi = @glob.Glob::compile("src/{lib,main}/v[0-9]_?.mbt")
  let mc = multi.captures("src/main/v7_x.mbt").unwrap()
  assert_eq(mc[1], "main")
  assert_eq(mc[2], "7")
  assert_eq(mc[3], "x")

  // Case-insensitive capture retains original case of candidate.
  let ci = @glob.Glob::compile(
    "SRC/*.MBT",
    options=@glob.Options::resolve(case_insensitive=true),
  )
  let ci_caps = ci.captures("src/Main.Mbt").unwrap()
  assert_eq(ci_caps[1], "Main")
}

///|
test "Glob::partition, has_glob_meta, boolean combinators, and column Diagnostics" {
  assert_false(@glob.has_glob_meta("pkgs/core/src"))
  assert_false(@glob.has_glob_meta("pkgs/\\*lit/src"))
  assert_true(@glob.has_glob_meta("pkgs/*.mbt"))
  assert_true(@glob.has_glob_meta("pkgs/a?b"))
  assert_true(@glob.has_glob_meta("pkgs/[0-9]"))
  assert_true(@glob.has_glob_meta("pkgs/{a,b}"))

  let g = @glob.Glob::compile("pkgs/core/src/**/*.mbt")
  let (base, rem) = g.partition()
  assert_eq(base.to_posix_string(), "pkgs/core/src")
  assert_eq(rem.pattern(), "**/*.mbt")

  let abs_g = @glob.Glob::compile("/etc/nginx/*.conf")
  let (abs_base, abs_rem) = abs_g.partition()
  assert_eq(abs_base.to_posix_string(), "/etc/nginx")
  assert_eq(abs_rem.pattern(), "*.conf")

  // Equivalence check between original glob and partitioned (base, rem).
  let candidates = [
    "pkgs/core/src/lib.mbt", "pkgs/core/src/a/b/c.mbt", "pkgs/core/src/.hid/x.mbt",
    "pkgs/core/other/lib.mbt", "other/lib.mbt", "pkgs/core/src/lib.txt",
  ]
  for cand in candidates {
    let direct = g.matches(cand)
    let p = @path.FsPath::parse(cand)
    let via_part = match p.strip_prefix(base) {
      Some(rel) => rem.matches(rel.to_posix_string())
      None => false
    }
    assert_eq(via_part, direct)
  }

  // Boolean combinators any / all / not_ satisfy truth tables and De Morgan's laws.
  let is_mbt = @glob.Glob::compile("**/*.mbt")
  let in_src = @glob.Glob::compile("src/**")
  let is_test = @glob.Glob::compile("**/*_test.mbt")
  let prod_src = @glob.Glob::all([is_mbt, in_src, is_test.not_()])
  let either = @glob.Glob::any([in_src, is_test])
  let dm_lhs = either.not_()
  let dm_rhs = @glob.Glob::all([in_src.not_(), is_test.not_()])

  for
    c in [
      "src/lib.mbt", "src/lib_test.mbt", "tests/lib_test.mbt", "README.md", "src/sub/mod.mbt",
      "docs/guide.html",
    ] {
    let m1 = is_mbt.matches(c)
    let m2 = in_src.matches(c)
    let m3 = is_test.matches(c)
    assert_eq(prod_src.matches(c), m1 && m2 && !m3)
    assert_eq(either.matches(c), m2 || m3)
    assert_eq(dm_lhs.matches(c), dm_rhs.matches(c))
  }

  // Column-span diagnostics.
  let diag_opt = try {
    let _ = @glob.Glob::compile("src/[z-a].mbt")
    None
  } catch {
    err => Some(err.diagnostic("src/[z-a].mbt"))
  }
  let diag = diag_opt.unwrap()
  assert_eq(diag.start, 5)
  assert_eq(diag.stop, 8)
  assert_true(diag.render("src/[z-a].mbt").contains("^^^"))
}

///|
test "1000-pattern GlobSet differential equivalence and TaggedGlobSet ordering" {
  // Build 1,000 diverse patterns spanning all 4 prefilter buckets + single-pass union automaton.
  let patterns : Array[String] = []
  let singles : Array[@glob.Glob] = []
  for i in 0..<250 {
    patterns.push("exact/file_\{i}.txt")
  }
  for i in 0..<250 {
    patterns.push("**/*.ext\{i}")
  }
  for i in 0..<250 {
    patterns.push("**/base_\{i}.cfg")
  }
  for i in 0..<150 {
    patterns.push("pkg_\{i}/**")
  }
  for i in 0..<100 {
    patterns.push("src/**/mod_\{i}_*.{mbt,js}")
  }
  for p in patterns {
    singles.push(@glob.Glob::compile(p))
  }
  let set = @glob.GlobSet::compile(patterns[:])
  assert_eq(set.length(), 1000)

  let probes = [
    "exact/file_0.txt", "exact/file_249.txt", "a/b/c.ext42", ".hidden/c.ext42", "a/.hidden.ext42",
    "deep/dir/base_17.cfg", "base_17.cfg", "a/.hid/base_17.cfg", "pkg_99/sub/file.mbt",
    "pkg_99/.hid/file.mbt", "pkg_99", "pkg_99/", "src/x/y/mod_55_core.mbt", "src/mod_55_core.js",
    "src/.hid/mod_55_core.mbt", "a//b.ext42", "unmatched/path.rs", "",
  ]
  for cand in probes {
    let expected : Array[Int32] = []
    for idx, g in singles {
      if g.matches(cand) {
        expected.push(idx)
      }
    }
    assert_eq(set.matching_indices(cand), expected)
    assert_eq(set.matches(cand), expected.length() > 0)
  }

  // GlobSet::matches_all and GlobSetBuilder heterogeneous options.
  let built = @glob.GlobSet::builder()
    .add_pattern("src/**")
    .add_pattern("**/*.mbt")
    .add(
      @glob.Glob::compile(
        "**/LIB.MBT",
        options=@glob.Options::resolve(case_insensitive=true),
      ),
    )
    .build()
  assert_true(built.matches_all("src/core/lib.mbt"))
  assert_false(built.matches_all("src/core/main.mbt"))

  // TaggedGlobSet returns payload tags in exact registration order.
  let tagged : @glob.TaggedGlobSet[String] = @glob.TaggedGlobSet::new()
  tagged.add_pattern("README.md", "doc")
  tagged.add_pattern("**/*.mbt", "lang:mbt")
  tagged.add_pattern("**/lib.mbt", "entry")
  tagged.add_pattern("src/**", "source")
  tagged.add_tagged(@glob.Glob::compile("src/**/lib.*"), "complex")
  assert_eq(tagged.length(), 5)
  assert_eq(tagged.matching_tags("src/core/lib.mbt").to_owned(), [
    "lang:mbt", "entry", "source", "complex",
  ])
  assert_eq(tagged.matching_tags("README.md").to_owned(), ["doc"])
  assert_eq(tagged.matching_tags("other.rs").to_owned(), [])
}
