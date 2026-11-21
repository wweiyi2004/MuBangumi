import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

const root = new URL("../", import.meta.url);
export const picomatchAdvisory = "https://github.com/advisories/GHSA-fc5q-39xc-vjpf";
const originals = {
  "2.3.2": "3a91656f440069aa8f8e15c9d695b9f6b2209df1eab2be8127c72cbcca45ff5f",
  "4.0.4": "ce57c04e04994b83e2ca566170fa192e6fe19d710bea6da00ce2f76d01c0dea4",
  "4.0.7": "4e1e05447668aa1e94366c5516a2bcd8f5fff800cc92b1d0cd7d77703b8618c4",
};
const anchor = "    const analysis = analyzeRepeatedExtglob(body, opts);";
// A single path segment containing an unrestricted star can absorb additional
// occurrences of itself. Keep the parsed segment once (optionally for '*').
// For more complex syntax use picomatch's existing literal fallback.
const replacement = anchor + `
    if (!analysis.risky && (token.type === 'plus' || token.type === 'star') &&
        body.includes('*') && splitTopLevel(body).length === 1) {
      if (/^[a-zA-Z0-9_.*? -]+$/.test(body) && !body.includes('**') && !opts.bash) {
        token.close = token.type === 'plus' ? ')' : ')?';
      } else if (tokens.slice(token.tokensIndex + 2).some(part =>
        part.type === 'star' || part.type === 'globstar')) {
        analysis.risky = true;
      }
    }`;

export function checkPicomatch({ install = false } = {}) {
  const lock = JSON.parse(readFileSync(new URL("package-lock.json", root), "utf8"));
  const copies = Object.entries(lock.packages).filter(([path]) => /(?:^|\/)node_modules\/picomatch$/.test(path));
  assert.ok(copies.length, "missing picomatch installations");
  for (const [path, entry] of copies) {
    const expected = originals[entry.version];
    assert.ok(expected, `review the fix for picomatch ${entry.version}`);
    assert.equal(entry.resolved, `https://registry.npmjs.org/picomatch/-/picomatch-${entry.version}.tgz`);
    const file = new URL(`${path}/lib/parse.js`, root);
    const source = readFileSync(file, "utf8");
    const original = source.replace(replacement, anchor);
    assert.equal(createHash("sha256").update(original).digest("hex"), expected, `${path}: unexpected parser`);
    assert.equal(original.split(anchor).length, 2);
    const patched = original.replace(anchor, () => replacement);
    if (install && source !== patched) writeFileSync(file, patched);
    else assert.equal(source === patched, true, `${path}: missing security patch, run npm ci`);
  }
  return copies.map(([path]) => path);
}

if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  checkPicomatch({ install: true });
}
