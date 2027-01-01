/// What the dock says and offers, computed from UI state alone (R22.2, UX
/// §8.8).
library;

import '../src/rust/api/types.dart';
import '../widgets/format.dart';

enum MoveStyle { filled, outlined, mark, text }

enum DockReplyKind {
  justShowMe('Just show me'),
  lostMe('That lost me'),
  notNow('Not now'),
  notNeeded('Not needed'),
  doChecks('Do the checks');

  const DockReplyKind(this.label);
  final String label;

  /// [label], in the singular when there is [one] thing to do.
  String labelFor({required bool one}) =>
      this == doChecks && one ? 'Do the check' : label;
}

class DockMove {
  const DockMove(this.label, [this.style = MoveStyle.filled]);
  final String label;
  final MoveStyle style;
}

class DockModel {
  const DockModel({this.prompt, this.move, this.replies = const []});
  final String? prompt;

  /// `null` while the teacher is waiting for a prediction.
  final DockMove? move;
  final List<DockReplyKind> replies;
}

/// The review stop on the following page, when it still has something to do.
class UpcomingReview {
  const UpcomingReview(this.estMin, this.concept);
  final double estMin;
  final String? concept;
}

/// What the recap dock offers when something in the lesson was left open: the
/// line, and the first step whose checks have no attempt (R22.2, UX §8.8).
class RecapSuggestion {
  const RecapSuggestion({
    required this.prompt,
    this.checksSegmentId,
    this.oneCheck = false,
  });
  final bool oneCheck;
  final String prompt;
  final String? checksSegmentId;
}

/// The closing prompt (UX §8.8): checks first, since they have a reply; labs
/// and other steps never block.
RecapSuggestion recapSuggestionFor(OpenSteps open) {
  String n(int count, String one) => '$count ${count == 1 ? one : '${one}s'}';
  if (open.checks > 0) {
    final minutes = open.checkMin.round();
    return RecapSuggestion(
      prompt:
          'That is the lesson. You skipped ${n(open.checks, 'check')}; '
          '${open.checks == 1 ? 'it takes' : 'they take'} about '
          '$minutes ${minutes == 1 ? 'minute' : 'minutes'} and '
          '${open.checks == 1 ? 'tells' : 'tell'} me what to bring back.',
      checksSegmentId: open.firstCheckSegmentId,
      oneCheck: open.checks == 1,
    );
  }
  final labs = open.labs > 0;
  final count = labs ? open.labs : open.otherSteps;
  if (count == 0) return const RecapSuggestion(prompt: 'That is the lesson.');
  return RecapSuggestion(
    prompt:
        'That is the lesson. ${n(count, labs ? 'lab' : 'step')} '
        '${count == 1 ? 'is' : 'are'} still open; do '
        '${count == 1 ? 'it' : 'them'} '
        '${labs ? 'at a computer ' : ''}when you can.',
  );
}

class DockInput {
  const DockInput({
    this.pace = Pace.withTeacher,
    this.kind,
    this.stopPlace,
    this.stopOpen = false,
    this.predictionOpen = false,
    this.checks = 0,
    this.answered = 0,
    this.right = 0,
    this.upcoming,
    this.isLast = false,
    this.recap,
    this.checksNext,
  });

  final Pace pace;

  /// The step's kind, or `null` on a review stop.
  final StepKind? kind;
  final StopPlace? stopPlace;

  /// The stop on screen still has items to do.
  final bool stopOpen;
  final bool predictionOpen;

  /// Visible checks on the step, how many are answered and how many right.
  final int checks, answered, right;
  final UpcomingReview? upcoming;
  final bool isLast;
  final RecapSuggestion? recap;

  /// While doing the checks that were skipped: where moving on goes once the
  /// page's own are answered.
  final String? checksNext;
}

const _passivePrompt =
    "Take your time. Tell me when you're ready, or if this loses you.";

DockModel dockFor(DockInput i) {
  final onward = i.checksNext;
  if (onward != null && i.checks > 0 && i.answered == i.checks) {
    final usual = dockFor(
      DockInput(
        pace: i.pace,
        kind: i.kind,
        checks: i.checks,
        answered: i.answered,
        right: i.right,
      ),
    );
    return DockModel(
      prompt: usual.prompt,
      move: DockMove(onward),
      replies: usual.replies,
    );
  }
  final finish = i.isLast ? const DockMove('Finish lesson') : null;
  if (i.pace == Pace.onMyOwn) {
    return DockModel(
      move:
          finish ??
          DockMove(
            'Next',
            i.predictionOpen ? MoveStyle.outlined : MoveStyle.filled,
          ),
    );
  }
  if (i.predictionOpen) {
    return const DockModel(
      prompt: 'A guess is fine. Being wrong here is useful.',
      replies: [DockReplyKind.justShowMe],
    );
  }
  if (i.kind == null) {
    return DockModel(
      prompt: i.stopOpen ? 'Do this now, or come back to it?' : null,
      move:
          finish ??
          DockMove(
            i.stopPlace == StopPlace.start ? 'Continue to step 1' : 'Continue',
          ),
      replies: [if (i.stopOpen) DockReplyKind.notNeeded],
    );
  }
  if (i.kind == StepKind.quiz && i.answered < i.checks) {
    return const DockModel(
      prompt: 'Have a go at the checks above.',
      move: DockMove('Skip checks', MoveStyle.outlined),
      replies: [DockReplyKind.lostMe],
    );
  }
  final next = i.upcoming;
  if (next != null) {
    return DockModel(
      prompt: next.concept == null
          ? _passivePrompt
          : 'Next is a short review of ${next.concept}, added from your '
                'question.',
      move: DockMove('Review · ${mins(next.estMin)}', MoveStyle.mark),
      replies: const [DockReplyKind.notNow],
    );
  }
  final move = finish ?? const DockMove('Continue');
  return switch (i.kind!) {
    StepKind.recap => DockModel(
      prompt: i.recap?.prompt ?? 'That is the lesson.',
      move: const DockMove('Finish lesson'),
      replies: [if (i.recap?.checksSegmentId != null) DockReplyKind.doChecks],
    ),
    StepKind.exercise => DockModel(
      prompt:
          'Mark it when you have run the tests. You can carry on meanwhile.',
      move: move,
    ),
    StepKind.quiz => DockModel(
      prompt: i.checks == 0
          ? _passivePrompt
          : i.right == i.checks
          ? '${i.right} of ${i.checks}. On we go.'
          : '${i.right} of ${i.checks}. The explanations above are worth a '
                'second read.',
      move: move,
    ),
    _ => DockModel(
      prompt: _passivePrompt,
      move: move,
      replies: const [DockReplyKind.lostMe],
    ),
  };
}
