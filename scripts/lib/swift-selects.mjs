/**
 * The column constants of the native readers, over all of `sources`. A name
 * defined twice has no value here, whatever each says: this check cannot tell
 * which one `Self.name` means. Nor has one that is not a single plain string.
 */
export function swiftConstants(sources) {
  const constants = new Map();
  for (const source of sources) {
    for (const [, name, literal] of source.matchAll(/\bstatic (?:let|var) (\w+)\b(?: = "([^"\n]*)"[ \t]*$)?/gm)) {
      constants.set(name, constants.has(name) ? undefined : literal);
    }
  }
  return constants;
}

/**
 * The native reads (StrengthReads, over PostgREST): `"table", [ ("select",
 * "a,b")` or `("select", Self.dayColumns)`, a `static let` in any one of the
 * readers. A select this cannot read is counted in `selects` and has no columns,
 * which check-selects fails on. "rpc/name" is a function's result table.
 */
export function swiftPairs(source, constants) {
  const found = [...source.matchAll(/"((?:rpc\/)?[a-z_0-9]+)",\s*\[\s*\("select",\s*(?:"([^"]*)"|Self\.(\w+))\)/g)].map(
    ([, relation, literal, name]) => ({ relation, columns: literal ?? constants.get(name) ?? "" }),
  );
  return { found, selects: source.match(/\("select",/g)?.length ?? 0 };
}
