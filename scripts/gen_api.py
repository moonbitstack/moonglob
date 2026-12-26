"""Generate docs/api.html from every package's pkg.generated.mbti and the
/// doc comments in its MoonBit sources.

Run from the repository root: python3 scripts/gen_api.py
CI re-runs it and fails on a diff, so the reference always follows the code.
"""

import html
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

PACKAGES = [
    ("moonglob", "moonbitstack/moonglob", "src", "facade · one import"),
    ("path", "moonbitstack/moonglob/path", "src/path", "POSIX.1-2017 · Win32"),
    ("glob", "moonbitstack/moonglob/glob", "src/glob", "fnmatch · globstar · braces"),
    ("ignore", "moonbitstack/moonglob/ignore", "src/ignore", "gitignore · .moonignore"),
]

DECL = re.compile(
    r"^(?:pub(?:\((?:all|open)\))?\s+)?(fn(?:\[[^\]]*\])?|let|struct|enum|suberror|trait|type)\s+"
    r"([A-Za-z_]\w*(?:::[A-Za-z_]\w*)?)"
)
ITEM = re.compile(r"^(?:pub(?:\((?:all|open)\))?\s+)?(suberror|struct|enum|trait|type)\s+(\w+)")
METHOD = re.compile(r"^pub\s+fn(?:\[[^\]]*\])?\s+(\w+)::(\w+)\s*\(")
FUNCTION = re.compile(r"^pub\s+fn(?:\[[^\]]*\])?\s+(\w+)\s*\(")
VALUE = re.compile(r"^pub\s+let\s+(\w+)")
TYPE_ALIAS = re.compile(r"^pub\s+type\s+(\w+)")
USING = re.compile(r"^pub\s+using\s+@(\w+)\s*\{(.*)\}", re.S)
IMPL = re.compile(r"^pub\s+impl(?:\[[^\]]*\])?\s+(.+?)\s+for\s+([@\w.]+)")


def esc(text):
    return html.escape(str(text), quote=True)


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower().replace("::", "-")).strip("-")


def prose(text):
    if not text:
        return ""
    paras = []
    for para in text.split("\n\n"):
        p = para.strip()
        if not p:
            continue
        out = esc(p)
        out = re.sub(r"`([^`]+)`", r"<code>\1</code>", out)
        out = re.sub(r"(https?://[^\s<]+)", r'<a href="\1">\1</a>', out)
        paras.append(f'<p class="doc">{out}</p>')
    return "\n".join(paras)


def intro_of(folder):
    pkg = ROOT / folder / "moon.pkg"
    lines = []
    if pkg.exists():
        for line in pkg.read_text(encoding="utf-8").splitlines():
            s = line.strip()
            if s.startswith("//"):
                lines.append(s[2:].strip())
            elif s == "":
                continue
            else:
                break
    return " ".join(line for line in lines if line and not line.startswith("http"))


def balanced(text):
    return (
        text.count("{") == text.count("}")
        and text.count("(") == text.count(")")
        and text.count("[") == text.count("]")
    )


def body_entries(body):
    entries = []
    for raw in body.splitlines():
        line = raw.strip()
        if not line or line.startswith("//"):
            continue
        comment = None
        if "//" in line:
            line, comment = line.split("//", 1)
            line = line.strip()
            comment = comment.strip()
        line = line.rstrip(",")
        m = re.match(r"([A-Za-z_]\w*)", line)
        if not m:
            continue
        entries.append({"sig": line, "name": m.group(1), "doc": comment or ""})
    return entries


def parse_mbti(folder):
    path = ROOT / folder / "pkg.generated.mbti"
    lines = path.read_text(encoding="utf-8").splitlines()
    items = []
    i = 0
    while i < len(lines):
        raw = lines[i]
        if not (raw.startswith("pub") or raw.startswith("type ") or raw.startswith("struct ")):
            i += 1
            continue
        block = [raw]
        i += 1
        while not balanced("\n".join(block)) and i < len(lines):
            block.append(lines[i])
            i += 1
        text = "\n".join(line.rstrip() for line in block)
        first = text.splitlines()[0].strip()

        m = re.match(r"^pub\s+impl(?:\[[^\]]*\])?\s+(.+?)\s+for\s+([@\w.]+)", first)
        if m:
            items.append({"kind": "impl", "name": f"{m.group(2)}: {m.group(1)}", "target": m.group(2), "text": text})
            continue
        m = USING.match(first)
        if m or first.startswith("pub using @") or first.startswith("pub using "):
            using_text = text.strip()
            alias = m.group(1) if m else "reexport"
            items.append({"kind": "using", "name": f"using-{alias}-{len(items)}", "text": using_text})
            continue
        m = ITEM.match(first)
        if m:
            kind = "error" if m.group(1) == "suberror" else m.group(1)
            entries = []
            if "{" in text:
                body = text.split("{", 1)[1].rsplit("}", 1)[0]
                entries = body_entries(body)
            items.append({"kind": kind, "name": m.group(2), "text": text, "entries": entries})
            continue
        m = METHOD.match(first)
        if m:
            items.append({"kind": "method", "owner": m.group(1), "name": f"{m.group(1)}::{m.group(2)}", "text": text})
            continue
        m = FUNCTION.match(first)
        if m:
            items.append({"kind": "fn", "name": m.group(1), "text": text})
            continue
        m = VALUE.match(first)
        if m:
            items.append({"kind": "value", "name": m.group(1), "text": text})
            continue
        m = TYPE_ALIAS.match(first)
        if m:
            items.append({"kind": "typealias", "name": m.group(1), "text": text})
            continue
        items.append({"kind": "other", "name": first, "text": text})
    return items


def docs_of(folder):
    out = {}
    for path in sorted((ROOT / folder).glob("*.mbt")):
        if path.name.endswith("_test.mbt") or path.name.endswith("_wbtest.mbt"):
            continue
        pending = []
        owner = None
        for raw in path.read_text(encoding="utf-8").splitlines():
            stripped = raw.strip()
            if stripped == "///|":
                pending = []
                continue
            if stripped.startswith("///"):
                pending.append(stripped[3:].strip())
                continue
            if stripped.startswith("#"):
                continue
            m = DECL.match(raw)
            if m:
                name = m.group(2)
                paras, cur = [], []
                for p in pending:
                    if p:
                        cur.append(p)
                    elif cur:
                        paras.append(" ".join(cur))
                        cur = []
                if cur:
                    paras.append(" ".join(cur))
                text = "\n\n".join(paras)
                if text:
                    out[name] = text
                pending = []
                kind = m.group(1)
                if kind in ("struct", "enum", "suberror", "trait") and raw.rstrip().endswith("{"):
                    owner = name
                continue
            if raw.startswith("}"):
                owner = None
                pending = []
                continue
            if owner is not None:
                m = re.match(r"^\s+(?:fn\s+)?(?:mut\s+)?([A-Za-z_]\w*)", raw)
                if m and "//" in raw:
                    comment = raw.split("//", 1)[1].strip()
                    if comment:
                        out[f"{owner}.{m.group(1)}"] = comment
                continue
            if raw.strip() and not raw[:1].isspace() and not raw.startswith("}"):
                pending = []
    return out


def anchor(short, name):
    return f"{slug(short)}-{slug(name)}"


def render_sig(text, extra_class=""):
    cls = "sig" + (f" {extra_class}" if extra_class else "")
    return f'<pre class="{cls}"><code>{esc(text.strip())}</code></pre>'


def render_package(short, module, folder, tag, shared_docs):
    items = parse_mbti(folder)
    docs = docs_of(folder)
    intro = intro_of(folder)

    errors = [it for it in items if it["kind"] == "error"]
    types = [it for it in items if it["kind"] in ("struct", "enum", "trait", "type", "typealias")]
    values = [it for it in items if it["kind"] == "value"]
    functions = [it for it in items if it["kind"] == "fn"]
    usings = [it for it in items if it["kind"] == "using"]
    impls = {}
    for it in items:
        if it["kind"] == "impl":
            impls.setdefault(it["target"], []).append(it)
    methods = {}
    for it in items:
        if it["kind"] == "method":
            methods.setdefault(it["owner"], []).append(it)

    nav = [f'<div class="api-nav__group"><b><a href="#{short}-top" style="text-decoration:none;color:inherit">{esc(short)}</a></b>']
    body = [
        f'<section class="api-pkg" id="{short}-top">',
        f'<span class="api-pkg__path">{esc(module)}</span>',
        f'<div class="api-pkg__head"><h2>{esc(short)}</h2><span class="api-pkg__tag">{esc(tag)}</span></div>',
        f'<p class="api-pkg__intro">{esc(intro)}</p>',
    ]
    rendered = set()

    def render_type(it):
        name = it["name"]
        kind = it["kind"]
        a = anchor(short, name)
        label = {"error": "error", "struct": "struct", "enum": "enum", "trait": "trait", "type": "type", "typealias": "alias"}[kind]
        text = [f'<article class="api-item" id="{a}" data-api-item="{esc(name)}">']
        text.append(
            f'<div class="api-item__head"><span class="kind kind--{"type" if kind != "error" else "error"}">{label}</span>'
            f'<span class="api-item__name">{esc(name)}</span></div>'
        )
        text.append(render_sig(it["text"]))
        doc = docs.get(name, "")
        text.append(prose(doc))
        if it["entries"]:
            rows = []
            for entry in it["entries"]:
                d = docs.get(f"{name}.{entry['name']}", entry["doc"])
                rows.append(f"<dt><code>{esc(entry['sig'])}</code></dt><dd>{esc(d) if d else '—'}</dd>")
            text.append(f'<dl class="fields">{"".join(rows)}</dl>')
        if impls.get(name):
            names = ", ".join(esc(impl["name"].split(": ", 1)[1]) for impl in impls[name])
            text.append(f'<ul class="impl-list"><li>impl {names}</li></ul>')
        for m in methods.get(name, []):
            ma = anchor(short, m["name"])
            text.append(f'<div class="member" id="{ma}" data-api-item="{esc(m["name"])}">')
            text.append(
                f'<div class="member__bar"><span class="kind kind--method">method</span>'
                f'<span class="member__name">{esc(m["name"])}</span></div>'
            )
            text.append(render_sig(m["text"]))
            text.append(prose(docs.get(m["name"], "")))
            text.append("</div>")
            rendered.add(m["name"])
        text.append("</article>")
        rendered.add(name)
        nav.append(f'<a href="#{a}">{esc(name)}</a>')
        for m in methods.get(name, []):
            nav.append(f'<a class="api-nav__sub" href="#{anchor(short, m["name"])}">{esc(m["name"].split("::", 1)[1])}</a>')
        return "\n".join(text)

    if errors:
        body.append('<div class="api-section-title">Errors</div>')
        for it in errors:
            body.append(render_type(it))
    if types:
        body.append('<div class="api-section-title">Types</div>')
        for it in types:
            body.append(render_type(it))
    if functions:
        body.append('<div class="api-section-title">Functions</div>')
        for it in functions:
            a = anchor(short, it["name"])
            body.append(f'<div class="member" id="{a}" data-api-item="{esc(it["name"])}">')
            body.append(
                f'<div class="member__bar"><span class="kind kind--fn">fn</span>'
                f'<span class="member__name">{esc(it["name"])}</span></div>'
            )
            body.append(render_sig(it["text"]))
            body.append(prose(docs.get(it["name"], "") or shared_docs.get(it["name"], "")))
            body.append("</div>")
            rendered.add(it["name"])
            nav.append(f'<a href="#{a}">fn {esc(it["name"])}</a>')
    if values:
        body.append('<div class="api-section-title">Values</div>')
        for it in values:
            a = anchor(short, it["name"])
            body.append(
                f'<div class="member" id="{a}" data-api-item="{esc(it["name"])}">'
                f'<div class="member__bar"><span class="kind kind--value">let</span>'
                f'<span class="member__name">{esc(it["name"])}</span></div>'
                f'{render_sig(it["text"])}{prose(docs.get(it["name"], ""))}</div>'
            )
            rendered.add(it["name"])
            nav.append(f'<a href="#{a}">let {esc(it["name"])}</a>')
    if usings:
        body.append('<div class="api-section-title">Re-exported</div>')
        body.append('<p class="api-pkg__intro">Reachable through this package; each item is documented in the package it comes from.</p>')
        a = f"{short}-reexports"
        lines = []
        for it in usings:
            rendered.add(it["name"])
            for line in it["text"].splitlines():
                if line.strip():
                    lines.append(f'<li>{render_sig(line)}</li>')
        body.append(
            f'<div class="member" id="{a}" data-api-item="reexports">'
            f'<ul class="using-lines">{"".join(lines)}</ul></div>'
        )
        rendered.add("reexports")
        nav.append(f'<a href="#{a}">re-exports</a>')

    declared = {it["name"] for it in items if it["kind"] not in ("impl", "method")}
    declared |= {it["name"] for it in items if it["kind"] == "method"}
    missing = sorted(declared - rendered)
    if missing:
        raise SystemExit(f"{module}: API renderer missed public items: {missing}")

    body.append("</section>")
    nav.append("</div>")
    return "\n".join(nav), "\n".join(body), len(rendered)


SHELL = r'''<!DOCTYPE html>
<html lang="en" data-theme="light">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>API reference — moonglob</title>
<meta name="description" content="Complete API reference for moonglob: path, glob, ignore and the root facade, generated from pkg.generated.mbti and source doc comments.">
<link rel="icon" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 72 72'%3E%3Crect width='72' height='72' rx='12' fill='%23f2e7d0'/%3E%3Crect x='1.4' y='1.4' width='69.2' height='69.2' rx='10.8' fill='none' stroke='%23101710' stroke-width='2.8'/%3E%3Cg transform='translate(4.32 4.32) scale(0.88)'%3E%3Cpath d='M24 13 H13.5 V59 H24 M48 13 H58.5 V59 H48' transform='translate(3 3)' fill='none' stroke='%23ffd400' stroke-width='9' stroke-linejoin='miter' stroke-linecap='butt'/%3E%3Cpath d='M24 13 H13.5 V59 H24 M48 13 H58.5 V59 H48' fill='none' stroke='%23ff3d95' stroke-width='9' stroke-linejoin='miter' stroke-linecap='butt'/%3E%3Cg stroke='%23101710' stroke-width='7.5' stroke-linecap='round'%3E%3Cline x1='36' y1='24' x2='36' y2='48'/%3E%3Cline x1='25.61' y1='30' x2='46.39' y2='42'/%3E%3Cline x1='46.39' y1='30' x2='25.61' y2='42'/%3E%3C/g%3E%3C/g%3E%3C/svg%3E" type="image/svg+xml">
<script>
(function () {
  var root = document.documentElement;
  var mode = sessionStorage.getItem("mg-theme") || "system";
  var tz = sessionStorage.getItem("mg-tz") || (Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC");
  var theme;
  if (mode === "light") theme = "light";
  else if (mode === "dark") theme = "dark";
  else if (mode === "scheduled") {
    var hour = new Date().getHours();
    try { hour = Number(new Intl.DateTimeFormat("en-GB", { timeZone: tz, hour: "2-digit", hour12: false }).format(new Date())); } catch (e) {}
    theme = hour >= 7 && hour < 19 ? "light" : "dark";
  } else {
    theme = matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
  }
  root.dataset.theme = theme;
  root.dataset.scheme = mode;
})();
</script>
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=Archivo+Black&family=Archivo:wght@400;500;600;700&family=Instrument+Serif:ital@0;1&family=Space+Mono:wght@400;700&display=swap" rel="stylesheet">
<link rel="stylesheet" href="assets/site.css">
<link rel="stylesheet" href="assets/api.css">
</head>
<body>
<header class="ticket">
  <div class="ticket__row">
    <a class="brand" href="index.html">
      <svg class="brand__logo" viewBox="0 0 72 72" aria-hidden="true">
        <g style="mix-blend-mode:var(--blend)">
          <path d="M24 13 H13.5 V59 H24 M48 13 H58.5 V59 H48" transform="translate(3 3)" fill="none" stroke="var(--yellow)" stroke-width="9" stroke-linejoin="miter" stroke-linecap="butt"/>
        </g>
        <g style="mix-blend-mode:var(--blend)">
          <path d="M24 13 H13.5 V59 H24 M48 13 H58.5 V59 H48" fill="none" stroke="var(--pink)" stroke-width="9" stroke-linejoin="miter" stroke-linecap="butt"/>
        </g>
        <g stroke="var(--ink)" stroke-width="7.5" stroke-linecap="round">
          <line x1="36" y1="24" x2="36" y2="48"/>
          <line x1="25.61" y1="30" x2="46.39" y2="42"/>
          <line x1="46.39" y1="30" x2="25.61" y2="42"/>
        </g>
      </svg>
      <span class="brand__name">moonglob</span>
      <span class="brand__issue">Proof № 03<br>reference</span>
    </a>
    <nav class="nav" aria-label="Primary">
      <a href="index.html">Index</a>
      <a href="guide.html">Guide</a>
      <a class="is-active" href="api.html">API</a>
      <a href="demo.html">Bench</a>
      <a class="nav__gh" href="https://github.com/moonbitstack/moonglob">GitHub ↗</a>
    </nav>
    <button class="theme-btn" id="theme-btn" type="button" aria-haspopup="dialog" aria-expanded="false" aria-controls="theme-drawer">
      <span class="theme-btn__lamp" aria-hidden="true"></span>
      <span id="theme-label">System</span>
    </button>
  </div>
  <div class="theme-drawer" id="theme-drawer" role="dialog" aria-label="Colour scheme and time zone" hidden>
    <div class="theme-drawer__head">Press sheet / colour proof</div>
    <div class="theme-options" role="group" aria-label="Colour mode">
      <button class="theme-opt" type="button" data-theme-mode="system">System</button>
      <button class="theme-opt" type="button" data-theme-mode="light">Light</button>
      <button class="theme-opt" type="button" data-theme-mode="dark">Dark</button>
      <button class="theme-opt" type="button" data-theme-mode="scheduled">Scheduled</button>
    </div>
    <label class="theme-tz">Time zone for scheduled mode
      <select id="theme-tz" aria-label="Time zone"></select>
    </label>
    <p class="theme-note">Scheduled prints light between 07:00 and 19:00 in the chosen zone, dark otherwise. Saved for this browsing session.</p>
  </div>
</header>

<main class="page">
  <div class="page-head">
    <div>
      <span class="eyebrow pine"><i></i>API reference · generated from interfaces</span>
      <h1>Every <em>cut</em>,<br>indexed.</h1>
    </div>
    <p class="page-head__note">Built from each package's <code>pkg.generated.mbti</code> and the doc comments in its sources. Anchors are stable; every public type, method, value and function is listed once in the package that owns it.</p>
  </div>
  <div class="api-layout">
    <nav class="api-nav" aria-label="API index">
      <div class="api-nav__head">Index of cuts</div>
%%NAV%%
    </nav>
    <div class="api-body">
      <p class="api-intro">Packages are listed from the facade down to the leaf engines. The root package <code>moonbitstack/moonglob</code> re-exports everything; import <code>moonbitstack/moonglob/path</code>, <code>/glob</code> or <code>/ignore</code> directly when you want their error types in scope for pattern matching.</p>
%%BODY%%
    </div>
  </div>
</main>

<footer class="colophon">
  <span class="colophon__mark">
    <svg viewBox="0 0 72 72" aria-hidden="true">
      <path d="M24 13 H13.5 V59 H24 M48 13 H58.5 V59 H48" transform="translate(3 3)" fill="none" stroke="var(--colophon-ghost)" stroke-width="9" stroke-linejoin="miter" stroke-linecap="butt"/>
      <path d="M24 13 H13.5 V59 H24 M48 13 H58.5 V59 H48" fill="none" stroke="var(--colophon-frame)" stroke-width="9" stroke-linejoin="miter" stroke-linecap="butt"/>
      <g stroke="var(--paper)" stroke-width="7.5" stroke-linecap="round">
        <line x1="36" y1="24" x2="36" y2="48"/>
        <line x1="25.61" y1="30" x2="46.39" y2="42"/>
        <line x1="46.39" y1="30" x2="25.61" y2="42"/>
      </g>
    </svg>
    moonglob — API reference · Apache-2.0
  </span>
  <span class="colophon__links">
    <a href="index.html">Home</a>
    <a href="guide.html">Guide</a>
    <a href="api.html">API</a>
    <a href="demo.html">Bench</a>
    <a href="https://github.com/moonbitstack/moonglob">github.com/moonbitstack/moonglob ↗</a>
  </span>
</footer>
<script type="module" src="assets/site.js"></script>
</body>
</html>
'''


def main():
    nav_parts = []
    body_parts = []
    summary = []
    shared_docs = {}
    for _, _, folder, _ in PACKAGES:
        for key, value in docs_of(folder).items():
            shared_docs.setdefault(key, value)
    for short, module, folder, tag in PACKAGES:
        nav, body, count = render_package(short, module, folder, tag, shared_docs)
        nav_parts.append(nav)
        body_parts.append(body)
        summary.append(f"{short}: {count} items")
    page = SHELL.replace("%%NAV%%", "\n".join(nav_parts)).replace("%%BODY%%", "\n".join(body_parts))
    out = ROOT / "docs" / "api.html"
    out.write_text(page, encoding="utf-8", newline="\n")
    print("wrote docs/api.html — " + " · ".join(summary))


if __name__ == "__main__":
    main()
