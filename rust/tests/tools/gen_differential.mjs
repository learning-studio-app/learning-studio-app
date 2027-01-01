// Drives the plugin's sidecar through one scripted session and records every call and the
// files it leaves behind, for tests/differential.rs.
// usage: node tests/tools/gen_differential.mjs <learning-studio checkout> <course checkout>
import { mkdtempSync, readFileSync, rmSync, writeFileSync, existsSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const plugin = resolve(process.argv[2] ?? '../learning-studio');
const course = resolve(process.argv[3] ?? '../course-llm-research-engineer');
const { LearningStudio } = await import(
  pathToFileURL(join(plugin, 'plugin/sidecars/learning_studio/lib/studio.mjs'))
);

const SERIES = 'llm-research-engineer-2027';
const dataRoot = mkdtempSync(join(tmpdir(), 'ls-diff-'));
let now = Date.parse('2027-01-11T18:00:00.000Z');
const studio = new LearningStudio({
  dataRoot, seriesId: SERIES, curriculumDir: course, mode: 'test', now: () => now,
});

const read = (rel) => JSON.parse(readFileSync(join(dataRoot, 'learner_repo', rel), 'utf8'));
const overlay = (l) => {
  const rel = `overlays/${SERIES}/${l}.overlay.json`;
  return existsSync(join(dataRoot, 'learner_repo', rel)) ? read(rel) : { ops: [] };
};
const state = () => read(`state/${SERIES}/learner_state.json`);
const ops = (l, type, status = 'active') =>
  overlay(l).ops.filter((o) => o.type === type && o.status === status);
const graph = JSON.parse(readFileSync(join(course, 'concept_graph.json'), 'utf8'));
const pops = new Map(
  graph.concepts.flatMap((c) => c.remedial_pop_questions.map((q) => [q.quiz_id, q])),
);
const baseQuiz = (l, id) =>
  JSON.parse(readFileSync(join(course, 'lectures', `${l}.json`), 'utf8')).quizzes.find((q) => q.quiz_id === id);

const actions = [];
const attempted = {};
let asks = 0;
let attempts = 0;
const uuid = (p, n) => `${p}-1111-4111-8111-${String(n).padStart(12, '0')}`;
const step = (action, run) => {
  now += 60_000;
  const recorded = { ...action, now_ms: now };
  actions.push(recorded);
  try {
    run();
  } catch (e) {
    throw new Error(`${JSON.stringify(action)}: ${e.code ?? e.message}`);
  }
  recorded.version = state().version;
};
const ask = (lecture_id, segment_id, text) => {
  const request_id = uuid('11111111', ++asks);
  step({ do: 'ask', request_id, lecture_id, segment_id, text }, () =>
    studio.ask({ request_id, lecture_id, question_text: text, pin: { segment_id } }));
};
const position = (lecture_id, segment_id) =>
  step({ do: 'position', lecture_id, segment_id }, () => studio.progressUpdate({ lecture_id, segment_id }));
const answer = (lecture_id, quiz_id, op_id, right, confidence) => {
  const op = op_id && overlay(lecture_id).ops.find((o) => o.op_id === op_id);
  const key = op?.type === 'insert_pop_question' ? op.payload : pops.get(quiz_id) ?? baseQuiz(lecture_id, quiz_id);
  const answer_index = right ? key.answer_index : (key.answer_index + 1) % key.choices.length;
  const attempt_id = `00000000-0000-4000-8000-${String(++attempts).padStart(12, '0')}`;
  step({ do: 'answer', lecture_id, quiz_id, op_id, answer_index, confidence }, () =>
    studio.quizSubmit({
      attempt_id, lecture_id, quiz_id, answer_index,
      ...(op_id ? { op_id } : {}), ...(confidence ? { confidence } : {}),
    }));
};
const mutate = (action, lecture_id, op_id) =>
  step({ do: action, lecture_id, op_id }, () =>
    studio.overlayMutate({ action, lecture_id, op_id, expected_version: state().version }));
const exercise = (lecture_id, exercise_id, status) =>
  step({ do: 'exercise', lecture_id, exercise_id, status }, () =>
    studio.exerciseUpdate({ lecture_id, exercise_id, status }));
const popId = (o) => o.payload.quiz_id ?? o.op_id;

position('L01', 'L01.S09');
ask('L01', 'L01.S09', 'Wait, what is a Jacobian?');
const [rq1, rq2] = ops('L01', 'insert_pop_question');
answer('L01', popId(rq1), rq1.op_id, true, 'high');
answer('L01', popId(rq2), rq2.op_id, false, 'low');
answer('L01', popId(rq2), rq2.op_id, true, 'medium');
answer('L01', 'L01.Q01', null, false, 'high');
answer('L01', 'L01.Q01', null, true, null);
exercise('L01', 'L01.EX1', 'in_progress');
exercise('L01', 'L01.EX1', 'self_reported_done');
position('L01', 'L01.S10');

// Dismiss and restore.
const warm = ops('L04', 'add_warmup_review')[0];
mutate('dismiss', 'L04', warm.op_id);
mutate('restore', 'L04', warm.op_id);

// Severe gaps: diagnostics, bridge, a gate and warm-ups.
ask('L01', 'L01.S25', 'What is a matrix?');
position('L10', 'L10.S01');
ask('L10', 'L10.S01', 'What is reverse mode autodiff?');
const diagnostic = ops('L10', 'insert_pop_question').find((o) => o.payload.diagnostic);
if (diagnostic) answer('L10', popId(diagnostic), diagnostic.op_id, false, null);
const bridge = ops('L10', 'insert_bridge_card')[0];
if (bridge) mutate('complete', 'L10', bridge.op_id);

// A missed gate check and a warm-up answered right.
const checks = [];
for (let i = 1; i <= 24; i++) {
  const l = `L${String(i).padStart(2, '0')}`;
  for (const type of ['add_prereq_gate', 'add_warmup_review']) {
    for (const o of ops(l, type)) checks.push([l, o]);
  }
}
const gate = checks.find(([, o]) => o.type === 'add_prereq_gate');
if (gate) {
  const [l, o] = gate;
  answer(l, o.payload.quiz_ids[0], o.op_id, false, 'high');
  answer(l, o.payload.quiz_ids[0], o.op_id, true, null);
  answer(l, o.payload.quiz_ids[1], o.op_id, true, null);
}
const warmups = checks.find(([, o]) => o.type === 'add_warmup_review');
if (warmups) {
  const [l, o] = warmups;
  for (const id of o.payload.quiz_ids.slice(0, 2)) answer(l, id, o.op_id, true, 'medium');
}

// Stretch, tangent, unknown words, a follow-up on a solved concept.
ask('L01', 'L01.S03', 'How does FlashAttention work?');
ask('L02', 'L02.S01', 'Why does speculative decoding preserve the target distribution?');
ask('L03', 'L03.S01', 'Could you say that again?');
ask('L01', 'L01.S09', 'How do I compute a Jacobian vector product?');

// Push one lecture past its extra minutes.
for (const text of [
  'What is entropy?', 'What is a gradient?', 'What is the chain rule?', 'What is a softmax?',
  'What is KL divergence?', 'What is an eigenvalue?', 'What is a Jacobian?',
]) {
  ask('L05', 'L05.S02', text);
}

// Spaced recurrence: review the solved card after it is due, and miss it.
now += 40 * 86_400_000;
const due = Object.values(state().fsrs_cards).filter((c) => c.quiz_id?.startsWith('math.jacobian.'));
for (const c of due.slice(0, 2)) answer(c.lecture_id, c.quiz_id, null, false, 'high');
ask('L04', 'L04.S01', 'Remind me what a Jacobian is?');
const over = ops('L05', 'insert_bridge_card', 'overflow')[0];
const active = ops('L05', 'insert_bridge_card')[0];
if (over && active) {
  mutate('dismiss', 'L05', active.op_id);
  mutate('restore', 'L05', over.op_id);
}

const done = { diagnostic: Boolean(diagnostic), bridge: Boolean(bridge), gate: Boolean(gate), warmup: Boolean(warmups), cap: Boolean(over && active), due: due.length };
if (Object.values(done).some((v) => !v)) throw new Error(`scenario not reached: ${JSON.stringify(done)}`);
studio.close();
const lectures = readdirSync(join(dataRoot, 'learner_repo', 'overlays', SERIES))
  .filter((f) => f.endsWith('.overlay.json'))
  .map((f) => f.slice(0, 3))
  .sort();
const fixture = {
  actions,
  state: state(),
  overlays: Object.fromEntries(lectures.map((l) => [l, overlay(l)])),
  journal: readFileSync(join(dataRoot, 'learner_repo', 'state', SERIES, 'gap_journal.jsonl'), 'utf8')
    .trimEnd().split('\n').map((line) => JSON.parse(line)),
};
rmSync(dataRoot, { recursive: true, force: true });
const out = join(dirname(fileURLToPath(import.meta.url)), '..', 'fixtures', 'differential.json');
writeFileSync(out, `${JSON.stringify(fixture)}\n`);
const count = (status) => lectures.flatMap((l) => fixture.overlays[l].ops).filter((o) => o.status === status).length;
console.log(`${actions.length} actions, ${fixture.journal.length} events, ops active=${count('active')} completed=${count('completed')} overflow=${count('overflow')} -> ${out}`);
console.log('gaps', Object.values(fixture.state.gaps).map((g) => `${g.concept_id}:${g.status}:${g.reopened_count ?? 0}`).join(' '));
