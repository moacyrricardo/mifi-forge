#!/usr/bin/env node
// i18n coverage check: lists every UI string that goes through t() and reports the ones a
// translation table is missing, plus placeholder ({n}, {s}, …) mismatches. No deps.
//
//   node tools/i18n-check.mjs            # checks pt-BR (exit 1 if anything is missing)
//   node tools/i18n-check.mjs zh         # same for Chinese (report only; zh may lag)
//   node tools/i18n-check.mjs --list     # print every key found
//
// Keys come from: t('…') / t("…") literals in js/nui/*.js (first argument, including the
// branches of a ternary), data-t="…" in the HTML pages, the label/tab/group of ROUTES, and
// tables marked with a /* i18n */ comment (string values of the object/array that follows).
// Values that arrive from the sidecar and are passed to t() are listed in EXTRA below.
import { readFileSync, readdirSync } from 'node:fs';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const JS = join(ROOT, 'js', 'nui');
const EXTRA = [
  '5 GHz', 'WPA3 only', 'Enterprise (802.1X)',                       // 3601 scan: reason (cgi-bin/api)
  'Good', 'Overheat', 'Dead', 'Over voltage', 'Cold', 'Unknown', 'Unspecified failure', // 3401 battery: health (power_supply)
];

/* Read a quoted JS string starting at s[i] (the quote). Returns [value, indexAfter]. */
function readStr(s, i) {
  const q = s[i]; let out = ''; i++;
  while (i < s.length && s[i] !== q) {
    if (s[i] === '\\') { const c = s[i + 1]; out += c === 'n' ? '\n' : c; i += 2; } else out += s[i++];
  }
  return [out, i + 1];
}
/* Index just past the bracket that closes the one at s[i]; skips strings. */
function closeOf(s, i) {
  let depth = 0;
  for (; i < s.length; i++) {
    const c = s[i];
    if (c === "'" || c === '"') { i = readStr(s, i)[1] - 1; continue; }
    if (c === '(' || c === '[' || c === '{') depth++;
    else if (c === ')' || c === ']' || c === '}') { depth--; if (depth === 0) return i + 1; }
  }
  return s.length;
}
/* String literals in s[a..b) that are values: not object keys, not compared against, not ''. */
function literals(s, a, b, { firstArgOnly = false } = {}) {
  const out = []; let depth = 0;
  for (let i = a; i < b; i++) {
    const c = s[i];
    if (c === '(' || c === '[' || c === '{') depth++;
    else if (c === ')' || c === ']' || c === '}') depth--;
    else if (c === ',' && depth === 0 && firstArgOnly) break;
    else if (c === "'" || c === '"') {
      const [v, j] = readStr(s, i);
      const before = s.slice(Math.max(a, i - 4), i), after = s.slice(j).match(/^\s*(.)/)?.[1];
      if ((!firstArgOnly || depth === 0) && v.length > 1 && (firstArgOnly || after !== ':') && !/[=!]==?\s*$/.test(before) && !/[\w\])]\s*\[\s*$/.test(before)) out.push(v);
      i = j - 1;
    }
  }
  return out;
}

const keys = new Map(); // key -> first place seen
const add = (k, where) => { if (!keys.has(k)) keys.set(k, where); };
for (const f of readdirSync(JS).filter((f) => f.endsWith('.js') && f !== 'i18n.js' && f !== 'mock.js')) {
  const s = readFileSync(join(JS, f), 'utf8');
  for (const m of s.matchAll(/(?<![\w.$])t\(/g)) {
    const open = m.index + 1, end = closeOf(s, open);
    literals(s, open + 1, end - 1, { firstArgOnly: true }).forEach((k) => add(k, f));
  }
  for (const m of s.matchAll(/\/\*\s*i18n\s*\*\//g)) {
    const open = s.slice(m.index).search(/[[{]/) + m.index;
    literals(s, open, closeOf(s, open)).forEach((k) => add(k, f + ' (i18n table)'));
  }
  if (f === 'app.js') {
    for (const m of s.matchAll(/\b(label|tab|group):\s*'((?:[^'\\]|\\.)*)'/g)) add(m[2].replace(/\\(.)/g, '$1'), f + ' (ROUTES)');
  }
}
for (const f of readdirSync(ROOT).filter((f) => f.endsWith('.html'))) {
  for (const m of readFileSync(join(ROOT, f), 'utf8').matchAll(/data-t="([^"]*)"/g)) add(m[1], f);
}
EXTRA.forEach((k) => add(k, 'sidecar value'));

/* Load the tables from i18n.js without a browser. */
const W = { localStorage: null, navigator: { language: 'en' } };
const doc = { documentElement: {} };
new Function('window', 'document', 'localStorage', 'navigator', readFileSync(join(JS, 'i18n.js'), 'utf8'))(W, doc, { getItem: () => null, setItem() {} }, W.navigator);
const args = process.argv.slice(2);
if (args.includes('--list')) { [...keys.keys()].sort().forEach((k) => console.log(k)); process.exit(0); }
const lang = args.find((a) => !a.startsWith('-')) || 'pt-BR';
const table = W.NUI_I18N.tables[lang];
if (!table) { console.error('no table for ' + lang + ' (have: ' + Object.keys(W.NUI_I18N.tables).join(', ') + ')'); process.exit(2); }

const ph = (s) => [...s.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort().join(',');
const missing = [], badPh = [];
for (const [k, where] of keys) {
  if (!(k in table)) missing.push(`${k}   [${where}]`);
  else if (ph(k) !== ph(table[k])) badPh.push(`${k}  →  ${table[k]}`);
}
const unused = Object.keys(table).filter((k) => !keys.has(k));
console.log(`${lang}: ${keys.size} keys, ${keys.size - missing.length} translated, ${missing.length} missing, ${badPh.length} placeholder mismatches, ${unused.length} unused entries`);
if (missing.length) console.log('\nmissing:\n  ' + missing.join('\n  '));
if (badPh.length) console.log('\nplaceholder mismatch:\n  ' + badPh.join('\n  '));
if (unused.length && args.includes('--unused')) console.log('\nunused:\n  ' + unused.join('\n  '));
process.exit(missing.length || badPh.length ? 1 : 0);
