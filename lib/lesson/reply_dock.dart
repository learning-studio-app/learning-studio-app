import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/review_stop.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/teacher_line.dart';
import 'dock_state.dart';
import 'reply_field.dart';

/// The dock's state for the page on screen.
DockModel dockModel(StudyController study) {
  final i = study.index;
  final last = i == study.items.length - 1;
  UpcomingReview? upcoming;
  if (!last) {
    if (study.items[i + 1] case TimelineItem_Stop(:final field0)
        when !field0.complete) {
      upcoming = UpcomingReview(field0.estMin, stopConcept(field0));
    }
  }
  return dockFor(switch (study.item) {
    TimelineItem_Step(:final field0) => () {
      final verdicts = [
        for (final q in field0.quizzes) study.quizState(q).verdictFor(q),
      ].nonNulls;
      return DockInput(
        pace: study.pace,
        kind: field0.kind,
        predictionOpen: field0.prediction?.status == PredictionStatus.open,
        checks: field0.quizzes.length,
        answered: verdicts.length,
        right: verdicts.where((v) => v.correct).length,
        upcoming: upcoming,
        isLast: last,
      );
    }(),
    TimelineItem_Stop(:final field0) => DockInput(
      pace: study.pace,
      stopPlace: field0.place,
      stopOpen:
          !field0.complete &&
          field0.items.any((o) => o.status == OpStatus.active),
      isLast: last,
    ),
  });
}

void _reply(BuildContext context, StudyController study, DockReplyKind kind) {
  switch (kind) {
    case DockReplyKind.justShowMe:
      study.resolveGate(study.anchorStep, skip: true);
    case DockReplyKind.lostMe:
      study.openLost();
    case DockReplyKind.notNow:
      study.skipReview();
    case DockReplyKind.notNeeded:
      if (study.item case TimelineItem_Stop(:final field0)) {
        dismissStop(context, study, field0);
      }
  }
}

/// The teacher's question and the quick replies other than moving on.
class DockPrompt extends StatelessWidget {
  const DockPrompt({super.key, required this.study, required this.model});
  final StudyController study;
  final DockModel model;

  @override
  Widget build(BuildContext context) {
    final prompt = model.prompt;
    final replies = [
      for (final kind in model.replies)
        AppButton(kind.label, onPressed: () => _reply(context, study, kind)),
    ];
    final question = prompt == null
        ? null
        : Container(
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: context.colors.accent, width: 2),
              ),
            ),
            child: Semantics(
              liveRegion: true,
              child: Text(prompt, style: voiceStyle(context)),
            ),
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 560 || context.layout.largeText;
        final actions = Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          children: replies,
        );
        if (narrow || question == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [?question, if (replies.isNotEmpty) actions],
          );
        }
        return Row(
          children: [
            Expanded(child: question),
            if (replies.isNotEmpty) ...[const SizedBox(width: 12), actions],
          ],
        );
      },
    );
  }
}

class _Move extends StatelessWidget {
  const _Move({required this.study, required this.move, this.expand = false});
  final StudyController study;
  final DockMove move;
  final bool expand;

  @override
  Widget build(BuildContext context) => AppButton(
    move.label,
    kind: switch (move.style) {
      MoveStyle.filled => ButtonKind.filled,
      MoveStyle.outlined => ButtonKind.outlined,
      MoveStyle.mark => ButtonKind.mark,
    },
    maxLines: context.layout.largeText ? 3 : 2,
    trailingIcon:
        move.label == 'Finish lesson' || context.layout.size.width < 360
        ? null
        : Icons.chevron_right,
    expand: expand,
    tooltip: context.layout.keys ? 'Next step  →' : null,
    onPressed: study.next,
  );
}

/// The row that never hides: Previous, the reply field and the move-on reply.
/// On one's own pace it is Previous, Ask, Next.
class DockRow extends StatelessWidget {
  const DockRow({super.key, required this.study, required this.model});
  final StudyController study;
  final DockModel model;

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final previous = study.index == 0 ? null : study.previous;
    final back = layout.expanded
        ? AppButton(
            'Previous',
            icon: Icons.chevron_left,
            semanticLabel: 'Previous step',
            tooltip: 'Previous step  ←',
            onPressed: previous,
          )
        : AppIconButton(
            Icons.chevron_left,
            label: 'Previous step',
            onPressed: previous,
          );
    final own = study.pace == Pace.onMyOwn;
    final Widget middle = own
        ? Center(
            child: AppButton(
              'Ask',
              icon: Icons.chat_bubble_outline,
              tooltip: layout.keys ? 'Ask  /' : null,
              onPressed: study.openAsk,
            ),
          )
        : ReplyField(study: study, maxLines: layout.largeText ? 3 : 5);
    final move = model.move;
    if (layout.largeText) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!own) ...[middle, const SizedBox(height: 8)],
          Row(
            children: [
              back,
              const SizedBox(width: 8),
              if (own) Expanded(child: middle),
              if (move != null)
                Expanded(
                  child: _Move(study: study, move: move, expand: true),
                ),
            ],
          ),
        ],
      );
    }
    // The move-on reply gives way, wrapping its label, before the field's
    // own words are cut.
    return LayoutBuilder(
      builder: (context, constraints) {
        final widest = layout.compact ? 164.0 : 240.0;
        final room = own
            ? widest
            : constraints.maxWidth - 60 - _hintWidth(context);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            back,
            const SizedBox(width: 4),
            Expanded(child: middle),
            if (move != null) ...[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: room.clamp(104, widest)),
                child: _Move(study: study, move: move),
              ),
            ],
          ],
        );
      },
    );
  }

  /// What the field needs to show its hint whole.
  double _hintWidth(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(
        text: study.turns.speaking ? 'Reply…' : replyHint,
        style: voiceStyle(context),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    // Its padding, and **Stop** while the teacher is speaking.
    return width + 30 + (study.turns.speaking ? 48 : 0);
  }
}

/// Short windows: the dock stands on the trailing edge (UX §5.1).
class DockStrip extends StatelessWidget {
  const DockStrip({super.key, required this.study, required this.model});
  final StudyController study;
  final DockModel model;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final move = model.move;
    final filled = move?.style == MoveStyle.filled;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        width: 56,
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: c.rule)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            AppIconButton(
              Icons.chevron_left,
              label: 'Previous step',
              size: 56,
              onPressed: study.index == 0 ? null : study.previous,
            ),
            AppIconButton(
              Icons.chat_bubble_outline,
              label: 'Reply or ask',
              size: 56,
              onPressed: study.openAsk,
            ),
            if (move != null)
              Tappable(
                onTap: study.next,
                label: move.label,
                minHeight: 56,
                minWidth: 56,
                alignment: Alignment.center,
                background: filled
                    ? c.accent
                    : move.style == MoveStyle.mark
                    ? c.markTint
                    : null,
                child: Icon(
                  move.label == 'Finish lesson'
                      ? Icons.check
                      : Icons.chevron_right,
                  color: filled ? c.onAccent : c.mark,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
