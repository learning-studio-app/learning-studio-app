/// Copy for model turns (UX §6.5, §8.6, §8.7).
library;

import '../settings/providers.dart';
import '../src/rust/api/types.dart';

/// Which model said it, and where that model runs.
String sourceTag(String model, HostClass host) => host == HostClass.internet
    ? '$model · online'
    : '$model · on ${hostClassWords(host)}';

String _count(BigInt n) => n.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (m) => '${m[1]},',
);

String usageLine(ModelTag tag) {
  final input = tag.inputTokens, output = tag.outputTokens;
  return [
    input == null || output == null
        ? 'tokens unknown'
        : '${_count(input)} in · ${_count(output)} out tokens',
    if (tag.costUsd != null) '\$${tag.costUsd!.toStringAsFixed(4)}',
  ].join(' · ');
}

String lessonUsageLine(LessonUsage usage) =>
    '${usage.replies} model ${usage.replies == 1 ? 'reply' : 'replies'} · '
    '${_count(usage.inputTokens)} in · ${_count(usage.outputTokens)} out tokens';

/// One line naming the cause (UX §8.6).
String failureLine(TurnFailure failure, ProviderProfile? profile) {
  if (failure.fellBack) {
    return "The model is not responding. I'll carry on from the course.";
  }
  final model = profile?.model ?? 'The model';
  final kind = profile?.kind;
  final who = kind == null || kind == ProviderKind.local
      ? 'The server'
      : providerName(kind);
  final status = failure.status;
  return switch (failure.kind) {
    FailureKind.offline =>
      "I can't reach the model while you're offline. Your message is saved, "
          "and I'll carry on from the course.",
    FailureKind.keyRejected => '$who rejected the key. Check it in Settings.',
    FailureKind.rateLimited => '$who is rate-limiting right now.',
    FailureKind.timeout => '$model did not answer in time.',
    FailureKind.unreachable =>
      "Can't reach ${failure.host}. Is the server running?",
    FailureKind.modelNotFound => 'Model not found on this server.',
    FailureKind.refused => '$model declined to answer.',
    FailureKind.server =>
      'The model could not answer${status == null ? '' : ' ($status)'}.',
  };
}

/// Said after the model has looked at why a graded check was disputed.
const answerKeyLine = "The answer key is the course's and stays as graded.";

String limitLine(int replies) =>
    'That is $replies model replies in this lesson. Keep using the model here?';
