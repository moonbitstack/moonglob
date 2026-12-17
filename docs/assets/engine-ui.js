// Thin bridge between the site's interactive desks and the moonglob engine
// compiled to JavaScript in src/examples/browser (emitted to docs/engine/).

let pending;

export function loadEngine() {
  if (!pending) pending = import("../engine/moonglob.js");
  return pending;
}

export async function inspectPath(raw, flavor) {
  const engine = await loadEngine();
  return JSON.parse(engine.inspect_path(raw, flavor));
}

export async function resolveJail(root, untrusted, flavor) {
  const engine = await loadEngine();
  const result = JSON.parse(engine.resolve_jail(root, untrusted, flavor));
  if (result.ok) result.inspect = await inspectPath(result.resolved, flavor);
  return result;
}

export async function joinPath(base, child, flavor) {
  const engine = await loadEngine();
  return JSON.parse(engine.join_path(base, child, flavor));
}

export async function relativePath(base, target, flavor) {
  const engine = await loadEngine();
  return JSON.parse(engine.relative_path(base, target, flavor));
}

export async function probeGlob(pattern, candidate, options = {}) {
  const engine = await loadEngine();
  return JSON.parse(engine.glob_probe(
    pattern,
    candidate,
    Boolean(options.caseInsensitive),
    Boolean(options.dot),
    options.literalSeparator !== false,
  ));
}

export async function probeGlobSet(patternsText, candidate, options = {}) {
  const engine = await loadEngine();
  return JSON.parse(engine.globset_probe(
    patternsText,
    candidate,
    Boolean(options.caseInsensitive),
    Boolean(options.dot),
    options.literalSeparator !== false,
  ));
}

export async function probeIgnore(rules, candidate, options = {}) {
  const engine = await loadEngine();
  return JSON.parse(engine.ignore_probe(
    rules,
    candidate,
    Boolean(options.isDir),
    Boolean(options.caseInsensitive),
  ));
}

export function failure(result) {
  return result && !result.ok
    ? `${result.error} — ${result.detail}`
    : "engine could not be loaded";
}

export function ruleLines(text) {
  return text.split(/\r?\n/);
}
