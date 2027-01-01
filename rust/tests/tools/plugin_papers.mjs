// Runs the plugin's own paper store over a data folder, for rust/tests/papers.rs.
// argv: data folder. stdin: [[method, argument], ...]. stdout: [result, ...].
import { readFileSync } from 'node:fs';
import * as plugin from '../fixtures/plugin_paper_store/paper_reader.mjs';

const store = new plugin.PaperReaderStore({
  dataRoot: process.argv[2],
  fetchImpl: () => {
    throw new Error('the round trip is offline');
  },
});
const results = [];
for (const [method, argument] of JSON.parse(readFileSync(0, 'utf8'))) {
  results.push(
    method === 'normalizeArxivId'
      ? plugin.normalizeArxivId(argument)
      : await store[method](argument),
  );
}
process.stdout.write(JSON.stringify(results));
