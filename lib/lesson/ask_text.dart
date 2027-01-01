import '../src/rust/api/types.dart';
import '../widgets/marks.dart';

/// R22.4: without a model the teacher never claims to have read free text.
const unreadLine =
    "I can't read free text without a model. I looked for course concepts in "
    'your question and found none.';

/// An unmatched question where a model is set up: nothing is claimed about
/// whether it was read.
const noMatchLine = 'No course concept matched your question.';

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

/// The on-device result as the one line under a model's answer (UX §6.3), or
/// `null` for a no-match, which is not shown then.
String? resultLine(AskResult result) {
  final c = result.classification;
  if (c == null || result.lowConfidence) return null;
  final minutes =
      result.addedMin ??
      result.added
          .where((o) => !o.overflow)
          .fold<double>(0, (a, o) => a + o.estMin);
  final added = !result.alreadyInPlace && minutes > 0
      ? ' · ${minutes.round()} min review added'
      : '';
  final what = switch (c.severity) {
    Severity.minor => 'small gap$added',
    Severity.moderate => 'gap$added',
    Severity.severe => 'deep gap$added',
    Severity.onLevel => 'on level',
    Severity.stretch => 'taught in ${c.taughtIn ?? 'a later lesson'}',
    Severity.tangent => 'outside this lesson$added',
  };
  return '${c.concept.title} · $what';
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
    // What this question added, not everything waiting on that stop.
    final total =
        result.addedMin?.round() ??
        here.fold<int>(0, (a, o) => a + o.estMin.round());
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
