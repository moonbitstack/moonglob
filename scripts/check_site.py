"""Static checks for the documentation site, README links and shared CSS rules.

Run from the repository root: python3 scripts/check_site.py
"""

import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
PAGES = ["index.html", "guide.html", "api.html", "demo.html"]
ASSETS = ["assets/site.css", "assets/site.js", "assets/engine-ui.js", "assets/api.css", "assets/logo.svg"]
README = "https://moonbitstack.github.io/moonglob/"

sys.path.insert(0, str(ROOT / "scripts"))
import gen_api  # noqa: E402

errors = []


def fail(message):
    errors.append(message)


def strip_supports_blocks(css):
    """Remove every `@supports not selector(::-webkit-scrollbar) { ... }` block."""
    pattern = re.compile(r"@supports\s+not\s+selector\(::-webkit-scrollbar\)\s*\{")
    out = []
    pos = 0
    while True:
        m = pattern.search(css, pos)
        if not m:
            out.append(css[pos:])
            break
        out.append(css[pos:m.start()])
        depth = 0
        i = m.end() - 1
        while i < len(css):
            if css[i] == "{":
                depth += 1
            elif css[i] == "}":
                depth -= 1
                if depth == 0:
                    i += 1
                    break
            i += 1
        pos = i
    return "".join(out)


def audit_css(label, css):
    if "@supports not selector(::-webkit-scrollbar)" not in css:
        fail(f"{label}: missing @supports not selector(::-webkit-scrollbar) fallback")
    stripped = strip_supports_blocks(re.sub(r"/\*.*?\*/", "", css, flags=re.S))
    for prop in ("scrollbar-width", "scrollbar-color"):
        if re.search(rf"(?<![\w-]){prop}\s*:", stripped):
            fail(f"{label}: {prop} appears outside @supports not selector(::-webkit-scrollbar)")
    if "prefers-reduced-motion" not in css:
        fail(f"{label}: missing prefers-reduced-motion rule")
    if "user-select: none" not in css or "-webkit-user-select: none" not in css:
        fail(f"{label}: missing global user-select lock")
    if "font-variant-ligatures: no-contextual" not in css:
        fail(f"{label}: missing ligature lock")
    for m in re.finditer(r"([^{}]+)\{([^{}]*)\}", stripped):
        selector, body = m.group(1).strip(), m.group(2)
        if selector.startswith("@"):
            continue
        if re.search(r"border-(?:left|right|top|bottom)\s*:", body):
            radius = re.search(r"border-radius\s*:\s*([^;]+)", body)
            if radius:
                value = radius.group(1).strip()
                if not re.fullmatch(r"0(?:px|em|rem|%)?", value):
                    fail(f"{label}: single-side border paired with border-radius in '{selector[:50]}'")
        if "border-left:" in body and "radius" in body and "50%" in body:
            fail(f"{label}: suspicious rounded left bar in '{selector[:50]}'")


def audit_html(page):
    path = DOCS / page
    if not path.exists():
        fail(f"missing docs/{page}")
        return ""
    text = path.read_text(encoding="utf-8")
    if 'lang="en"' not in text[:300]:
        fail(f"docs/{page}: missing <html lang=\"en\">")
    icon = re.search(r'<link rel="icon" href="([^"]+)"', text)
    if not icon:
        fail(f"docs/{page}: missing data-URI icon")
    else:
        href = icon.group(1)
        if not href.startswith("data:image/svg+xml,"):
            fail(f"docs/{page}: icon is not an SVG data URI")
        if "xmlns='http://www.w3.org/2000/svg'" not in href:
            fail(f"docs/{page}: icon data URI lacks xmlns with single quotes")
        if href.count("'") < 4:
            fail(f"docs/{page}: icon data URI should use single quotes inside SVG")
    for target in ("index.html", "guide.html", "api.html", "demo.html"):
        if f'href="{target}"' not in text:
            fail(f"docs/{page}: missing link to {target}")
    repo = "https://github.com/moonbitstack/moonglob"
    if text.count(repo) < 2:
        fail(f"docs/{page}: GitHub repository link must appear in header and footer")
    if 'id="theme-btn"' not in text or 'id="theme-tz"' not in text:
        fail(f"docs/{page}: missing theme switcher or time-zone select")
    for mode in ("system", "light", "dark", "scheduled"):
        if f'data-theme-mode="{mode}"' not in text:
            fail(f"docs/{page}: missing theme mode {mode}")
    if 'src="assets/site.js"' not in text:
        fail(f"docs/{page}: missing site.js")
    if 'href="assets/site.css"' not in text:
        fail(f"docs/{page}: missing site.css")
    if page == "api.html" and 'href="assets/api.css"' not in text:
        fail("docs/api.html: missing api.css")
    styles = "\n".join(re.findall(r"<style[^>]*>(.*?)</style>", text, flags=re.S))
    css = styles
    for stylesheet in ("assets/site.css", "assets/api.css"):
        if f'href="{stylesheet}"' in text:
            css += "\n" + (DOCS / stylesheet).read_text(encoding="utf-8")
    audit_css(f"docs/{page}", css)
    return text


def main():
    for asset in ASSETS:
        if not (DOCS / asset).exists():
            fail(f"missing docs/{asset}")

    for page in PAGES:
        audit_html(page)

    site_css = (DOCS / "assets/site.css").read_text(encoding="utf-8")
    for required in (
        "@supports selector(::-webkit-scrollbar)",
        "at-top",
        "pre::-webkit-scrollbar",
        ".tabs::-webkit-scrollbar",
    ):
        if required not in site_css:
            fail(f"assets/site.css: missing custom scrollbar part {required}")

    # README entry points and logo.
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    for entry in (
        README,
        README + "guide.html",
        README + "api.html",
        "https://mooncakes.io/docs/moonbitstack/moonglob",
        "docs/assets/logo.svg",
    ):
        if entry not in readme:
            fail(f"README.md: missing entry {entry}")

    # API reference must cover every public mbti item.
    api_html = (DOCS / "api.html").read_text(encoding="utf-8")
    rendered = set(re.findall(r'data-api-item="([^"]+)"', api_html))
    total = 0
    for _, module, folder, _ in gen_api.PACKAGES:
        items = gen_api.parse_mbti(folder)
        for item in items:
            name = item["name"]
            total += 1
            if item["kind"] in ("impl",):
                continue
            if item["kind"] == "using":
                if "data-api-item=\"reexports\"" not in api_html and name not in rendered:
                    fail(f"{module}: re-export {name} missing from docs/api.html")
                continue
            if name not in rendered:
                fail(f"{module}: public item {name} missing from docs/api.html")
    if total == 0:
        fail("no API items parsed from pkg.generated.mbti files")

    # Build outputs stay untracked.
    gitignore = (ROOT / ".gitignore").read_text(encoding="utf-8")
    if "docs/engine/" not in gitignore:
        fail(".gitignore must ignore docs/engine/")
    moonignore = (ROOT / ".moonignore").read_text(encoding="utf-8")
    if "src/examples/" not in moonignore:
        fail(".moonignore must exclude src/examples/")
    if (ROOT / ".git").exists():
        tracked = subprocess.run(
            ["git", "ls-files", "docs/engine"],
            cwd=ROOT, capture_output=True, text=True, encoding="utf-8",
        ).stdout.strip()
        if tracked:
            fail(f"built engine must not be committed: {tracked}")

    if errors:
        for message in errors:
            print("FAIL:", message)
        return 1
    print(f"PASS: {len(PAGES)} pages checked, {total} API items present, CSS and README gates clean")
    return 0


if __name__ == "__main__":
    sys.exit(main())
