// Writes tests/fixtures/fsrs_vectors.json from the plugin's scheduler.
// usage: node tests/tools/gen_fsrs.mjs <learning-studio checkout>
import { writeFileSync } from 'node:fs';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const plugin = resolve(process.argv[2] ?? '../learning-studio');
const fsrs = await import(pathToFileURL(join(plugin, 'plugin/sidecars/learning_studio/lib/fsrs.mjs')));

const DAY = 86400000;
const ELAPSED = [0, 5 * 60000, 0.5 * DAY, DAY, 7 * DAY, 90 * DAY];
const START = Date.parse('2027-01-11T18:00:00.000Z');

const reviews = [];
const record = (card, rating, now) => {
  const expected = fsrs.reviewCard(card, rating, now);
  reviews.push({ card, rating, now_ms: now, expected });
  return expected;
};

// One card in every state, then every rating after every delay.
const fresh = fsrs.newCard('L01:math.jacobian:math.jacobian.RQ1', {
  concept_id: 'math.jacobian', quiz_id: 'math.jacobian.RQ1', lecture_id: 'L01',
});
const learning = fsrs.reviewCard(fresh, 1, START);
const review = fsrs.reviewCard(fresh, 3, START);
const relearning = fsrs.reviewCard(review, 1, Date.parse(review.due_at));
const matured = fsrs.reviewCard(fsrs.reviewCard(review, 3, START + 5 * DAY), 3, START + 30 * DAY);
for (const card of [fresh, learning, review, relearning, matured]) {
  for (const rating of [1, 2, 3, 4]) {
    for (const elapsed of ELAPSED) {
      const last = card.last_reviewed_at ? Date.parse(card.last_reviewed_at) : START;
      record(card, rating, last + elapsed);
    }
  }
}

// Chains of six, ratings and delays from a fixed linear congruential sequence.
let seed = 7;
const next = (n) => {
  seed = (seed * 1103515245 + 12345) % 2147483648;
  return Math.floor(seed / 65536) % n;
};
for (let chain = 0; chain < 60; chain++) {
  let card = fsrs.newCard(`c${chain}`, { concept_id: `c${chain}`, quiz_id: 'q' });
  let now = START + chain * 1000;
  for (let step = 0; step < 6; step++) {
    card = record(card, 1 + next(4), now);
    now += ELAPSED[next(ELAPSED.length)] + next(1000);
  }
}

const retrievability = [];
for (const elapsed of [-1, 0, 0.01, 0.5, 1, 3, 7, 30, 90, 1000]) {
  for (const stability of [0, 0.1, 0.4, 3.173, 15.69105, 500]) {
    retrievability.push({ elapsed, stability, expected: fsrs.retrievability(elapsed, stability) });
  }
}
const ratings = [];
for (const correct of [true, false]) {
  for (const confidence of [null, 'low', 'medium', 'high', ' High ', 'x']) {
    ratings.push({ correct, confidence, expected: fsrs.ratingFromOutcome(correct, confidence) });
  }
}
const ids = [];
for (const concept_id of [null, 'math.jacobian']) {
  for (const quiz_id of [null, 'Q1']) {
    for (const lecture_id of [null, 'L04', 'SUP-abc', 'nope']) {
      const input = { concept_id, quiz_id, lecture_id };
      ids.push({ ...input, expected: fsrs.fsrsCardId(input) });
    }
  }
}
const pool = reviews.filter((_, i) => i % 11 === 0).map((r, i) => ({ ...r.expected, card_id: `d${i}` }));
pool.push({ card_id: 'nodue', stability: 1 }, { card_id: 'nulldue', stability: 2, due_at: null });
const cards = Object.fromEntries(pool.map((c) => [c.card_id, c]));
const due = [START, START + DAY, START + 30 * DAY].map((now_ms) => ({
  now_ms, cards, expected: fsrs.dueCards(cards, now_ms).map((c) => c.card_id),
}));

const out = join(dirname(fileURLToPath(import.meta.url)), '..', 'fixtures', 'fsrs_vectors.json');
writeFileSync(out, `${JSON.stringify({ reviews, retrievability, ratings, ids, due })}\n`);
console.log(`${reviews.length} reviews -> ${out}`);
