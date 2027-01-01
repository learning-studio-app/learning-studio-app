#!/usr/bin/env node
// Copies the plugin's paper store into rust/tests/fixtures, so the round-trip test
// (rust/tests/papers.rs) runs without a checkout of the plugin.
//
//   node tool/refresh_plugin_paper_store.mjs ../learning-studio
//
// paper_reader.mjs is copied byte for byte. The few names it imports from the rest of the
// plugin are written out as small modules, with the constants read from the checkout.
import { execFileSync } from 'node:child_process';
import { copyFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const plugin = resolve(process.argv[2] ?? '../learning-studio');
const lib = join(plugin, 'plugin/sidecars/learning_studio/lib');
const out = join(dirname(fileURLToPath(import.meta.url)), '../rust/tests/fixtures/plugin_paper_store');
const load = (name) => import(pathToFileURL(join(lib, name)).href);

const { RESERVED_SERIES_IDS } = await load('git_repo.mjs');
const { SERIES_ID_RE } = await load('storage.mjs');
const commit = execFileSync('git', ['-C', plugin, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim();

mkdirSync(out, { recursive: true });
copyFileSync(join(lib, 'paper_reader.mjs'), join(out, 'paper_reader.mjs'));
const write = (name, body) =>
  writeFileSync(join(out, name), `// Written by tool/refresh_plugin_paper_store.mjs. Do not edit.\n${body}`);
write('git_repo.mjs', `export const RESERVED_SERIES_IDS = new Set(${JSON.stringify([...RESERVED_SERIES_IDS])});\n`);
write('storage.mjs', `export const SERIES_ID_RE = ${SERIES_ID_RE};\n`);
write(
  'inbox_reducer.mjs',
  `export class ApiError extends Error {
  constructor(status, code, extra = {}) {
    super(\`\${code} \${JSON.stringify(extra)}\`);
    this.status = status;
    this.code = code;
  }
}
`,
);
// Only probes and code requests use these; the round trip makes neither.
write('prompt_overrides.mjs', 'export const sanitizePersonaFragment = (text) => text;\n');
write('settings.mjs', 'export const validateAgentId = (id) => id;\n');
write(
  'SOURCE.mjs',
  `// paper_reader.mjs is from the learning-studio plugin (Apache-2.0), commit ${commit}.\n`,
);
console.log(`copied from ${commit}`);
