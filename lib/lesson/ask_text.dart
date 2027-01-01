import '../src/rust/api/types.dart';
import '../widgets/marks.dart';

/// R22.4: without a model the teacher never claims to have read free text.
const unreadLine =
    "I can't read free text without a model. I looked for course concepts in "
    'your question and found none.';

/// The verdict line of UX §6.3, as (bold concept, rest).
(String?, String) verdictLine(AskResult result) {
  final c = result.classification;
  if (c == null || result.lowConfidence) {
    return (null, unreadLine);
  }
  final title = c.concept.title;
  final relation = relationWords(c.relation, c.taughtIn);
  return switch (c.severity) {
    Severity.minor => (title, ' · small gap · $relation'),
    Severity.moderate => (title, ' · gap · $relation'),
    Severity.severe => (title, ' · deep gap · $relation'),
    Severity.onLevel when c.relation == Relation.taught => (
      title,
      ' is what this step teaches.',
    ),
    Severity.onLevel => (title, " · you're close on this."),
    Severity.stretch => (
      title,
      ' is ahead of the course · taught in '
          '${c.taughtIn ?? 'a later lesson'}.',
    ),
    Severity.tangent => (title, " is outside this lesson's path."),
  };
}

String _join(List<String> parts) => parts.length < 2
    ? parts.join()
    : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';

List<String> _phrases(List<AddedOp> ops) {
  int minutes(OpKind k) =>
      ops.where((o) => o.kind == k).fold(0, (a, o) => a + o.estMin.round());
  int count(OpKind k) => ops.where((o) => o.kind == k).length;
  return [
    if (count(OpKind.bridge) > 0) 'a ${minutes(OpKind.bridge)} min bridge',
    if (count(OpKind.check) > 0)
      count(OpKind.check) == 1 ? '1 check' : '${count(OpKind.check)} checks',
    if (count(OpKind.warmup) > 0) 'a ${minutes(OpKind.warmup)} min warm-up',
    if (count(OpKind.stretch) > 0) 'a ${minutes(OpKind.stretch)} min preview',
    if (count(OpKind.annotation) > 0) 'a margin note',
    if (count(OpKind.resource) > 0) 'a resource',
    if (count(OpKind.suggestSkip) > 0) 'a suggestion to skip ahead',
  ];
}

/// "What changed", one line per sentence.
List<String> changeLines(AskResult result, String lectureId) {
  if (result.alreadyInPlace) return ['Its review is already in place.'];
  final c = result.classification;
  if (c == null || result.lowConfidence) {
    return ['Your question is saved with this step.'];
  }
  final scheduled = result.added.where((o) => !o.overflow).toList();
  final overflow = result.added.where((o) => o.overflow).toList();
  final here = scheduled
      .where((o) => o.lectureId == lectureId && !o.diagnostic)
      .toList();
  final diagnostics = scheduled.where((o) => o.diagnostic).length;
  final lines = <String>[];
  if (here.isNotEmpty) {
    final total = here.fold(0, (a, o) => a + o.estMin.round());
    final gap = const [
      Severity.minor,
      Severity.moderate,
      Severity.severe,
    ].contains(c.severity);
    lines.add(
      'Added after this step: ${_join(_phrases(here))}'
      '${gap ? ' (+$total min)' : ''}.',
    );
  }
  if (diagnostics > 0) {
    lines.add(
      'First, $diagnostics quick '
      '${diagnostics == 1 ? 'check' : 'checks'} on what it builds on.',
    );
  }
  final later = <String, List<AddedOp>>{};
  for (final op in scheduled) {
    if (op.lectureId != lectureId) (later[op.lectureId] ??= []).add(op);
  }
  for (final entry in later.entries) {
    if (entry.value.any((o) => o.kind == OpKind.gate)) {
      lines.add('${entry.key} will start with a short check.');
    }
    final rest = _phrases(entry.value);
    if (rest.isNotEmpty) {
      lines.add('Added to ${entry.key}: ${_join(rest)}.');
    }
  }
  if (overflow.isNotEmpty) {
    lines.add(
      'This lesson already has 30 extra minutes. These are saved but not '
      'scheduled: ${_join(_phrases(overflow))}.',
    );
  }
  if (lines.isEmpty) {
    lines.add(
      c.severity == Severity.onLevel && c.relation == Relation.taught
          ? 'Nothing added. Keep going; the checks ahead cover it.'
          : 'Nothing added.',
    );
  }
  return lines;
}

String tutorStatus(TutorOutcome outcome, String lectureId) => switch (outcome) {
  TutorOutcome_PlanUpdated(:final added) =>
    'Plan updated: ${_join(_phrases(added))}',
  TutorOutcome_SuggestionWithdrawn() => 'Suggestion withdrawn',
  TutorOutcome_NoChange() => 'Reviewed, no change',
  TutorOutcome_ReplyUnusable() =>
    'Tutor reply could not be used. The plan above stands.',
};

(String, bool) tutorError(ErrorKind kind) => switch (kind) {
  ErrorKind.offline => (
    'Tutor unavailable offline. Your question is saved.',
    false,
  ),
  ErrorKind.keyRejected => (
    'Claude rejected the key. Check it in Settings.',
    false,
  ),
  ErrorKind.rateLimited => ('The tutor is rate-limited right now.', true),
  _ => ('The tutor could not answer.', true),
};

const privacyStatement =
    'Your progress, answers, questions and notes are stored on this device '
    'only. There is no account and nothing is uploaded. The app downloads '
    'course files from GitHub. If you add a Claude API key, each question you '
    'ask is sent to Anthropic with the step you were on; nothing else is sent. '
    'Video links open in YouTube, outside this app.';

const tutorDisclosure =
    "Sent: your question, the step's title and summary, the concepts this "
    'lecture covers, and what the on-device check found. Not sent: your notes, '
    'your other questions, your answer history, anything identifying you or '
    'this device.';
