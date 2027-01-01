import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/review_stop.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/teacher_line.dart';
import 'ask_bar.dart';
import 'dock_state.dart';
import 'voice_widgets.dart';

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
        recap: study.recapSuggestion,
        checksNext: study.checksNext,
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

/// What a quick reply does, from the dock or from a chip.
void runReply(BuildContext context, StudyController study, DockReplyKind kind) {
  switch (kind) {
    case DockReplyKind.justShowMe:
      study.resolveGate(study.anchorStep, skip: true);
    case DockReplyKind.lostMe:
      study.openLost();
    case DockReplyKind.notNow:
      study.skipReview();
    case DockReplyKind.doChecks:
      study.doChecks();
    case DockReplyKind.notNeeded:
      if (study.item case TimelineItem_Stop(:final field0)) {
        dismissStop(context, study, field0);
      }
  }
}

/// The teacher's question and the first quick reply other than moving on.
/// The teacher's question in the dock: the one text there that may be cut.
const dockQuestionKey = ValueKey('dock question');

class DockPrompt extends StatefulWidget {
  const DockPrompt({
    super.key,
    required this.study,
    required this.model,
    this.lines,
    this.replies = true,
  });
  final StudyController study;
  final DockModel model;

  /// Beside an open panel the replies are its chips.
  final bool replies;

  /// The most lines the question takes before it is cut; whole on a tap or
  /// with focus. `null` never cuts.
  final int? lines;

  @override
  State<DockPrompt> createState() => _DockPromptState();
}

class _DockPromptState extends State<DockPrompt> {
  bool _whole = false;

  bool _cut(BuildContext context, String text, int lines, BoxConstraints room) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: voiceStyle(context)),
      maxLines: lines,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: math.max(0, room.maxWidth - 2));
    final cut = painter.didExceedMaxLines;
    painter.dispose();
    return cut;
  }

  @override
  void didUpdateWidget(DockPrompt old) {
    super.didUpdateWidget(old);
    if (old.model.prompt != widget.model.prompt) _whole = false;
  }

  @override
  Widget build(BuildContext context) {
    final study = widget.study;
    // Coming back partway down a page, the teacher first says where that is.
    final reentry = study.reentryLine;
    final prompt = reentry ?? widget.model.prompt;
    // The others are chips in the panel.
    final shown = widget.replies
        ? widget.model.replies.take(1)
        : const <DockReplyKind>[];
    final replies = [
      for (final DockReplyKind kind in shown)
        AppButton(
          kind.labelFor(one: study.recapSuggestion?.oneCheck ?? false),
          maxLines: 1,
          onPressed: () => runReply(context, study, kind),
        ),
    ];
    final large = context.layout.largeText;
    final lines = _whole || large || widget.lines == null
        ? null
        : reentry != null
        ? 2
        : widget.lines;
    final text = prompt == null
        ? null
        : Semantics(
            liveRegion: true,
            child: Text(
              prompt,
              key: dockQuestionKey,
              maxLines: lines,
              overflow: lines == null ? null : TextOverflow.ellipsis,
              style: voiceStyle(context).copyWith(color: context.colors.ink2),
            ),
          );
    // Only a question that was cut, or opened, is something to press.
    final question = text == null
        ? null
        : LayoutBuilder(
            builder: (context, room) {
              final cut =
                  _whole ||
                  (lines != null && _cut(context, prompt!, lines, room));
              return cut
                  ? Tappable(
                      onTap: () => setState(() => _whole = !_whole),
                      label: prompt,
                      // Says there is more, and how to put it away.
                      child: Row(
                        children: [
                          Expanded(child: text),
                          Icon(
                            _whole ? Icons.expand_less : Icons.expand_more,
                            size: 20,
                            color: context.colors.ink2,
                          ),
                        ],
                      ),
                    )
                  : text;
            },
          );
    final actions = Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      children: replies,
    );
    if (large || question == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [?question, if (replies.isNotEmpty) actions],
      );
    }
    // On a phone the replies wrap under a question they would squeeze past
    // its two lines (UX §5.4).
    Widget beside() => Row(
      children: [
        Expanded(child: question),
        if (replies.isNotEmpty) ...[const SizedBox(width: 4), actions],
      ],
    );
    if (!context.layout.compact || lines == null || replies.isEmpty) {
      return beside();
    }
    return LayoutBuilder(
      builder: (context, room) {
        var taken = 4.0;
        for (final DockReplyKind kind in shown) {
          final painter = TextPainter(
            text: TextSpan(
              text: kind.labelFor(
                one: widget.study.recapSuggestion?.oneCheck ?? false,
              ),
              style: context.text.button,
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          taken += painter.width + 32;
          painter.dispose();
        }
        final left = BoxConstraints(maxWidth: room.maxWidth - taken);
        return _cut(context, prompt!, lines, left)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [question, actions],
              )
            : beside();
      },
    );
  }
}

class _Move extends StatelessWidget {
  const _Move({
    required this.study,
    required this.move,
    this.expand = false,
    this.icon = true,
  });
  final StudyController study;
  final DockMove move;
  final bool expand;
  final bool icon;

  @override
  Widget build(BuildContext context) => AppButton(
    move.label,
    kind: switch (move.style) {
      MoveStyle.filled => ButtonKind.filled,
      MoveStyle.outlined => ButtonKind.outlined,
      MoveStyle.mark => ButtonKind.mark,
    },
    maxLines: context.layout.largeText ? 3 : 1,
    trailingIcon: move.label == 'Finish lesson' || !icon
        ? null
        : Icons.chevron_right,
    expand: expand,
    tooltip: context.layout.keys ? 'Next step  →' : null,
    onPressed: study.next,
  );
}

/// The row that never hides: Previous, the prompt beside the page or the
/// **Ask** bar on narrow windows, and the move-on reply. No text field.
class DockRow extends StatelessWidget {
  const DockRow({
    super.key,
    required this.study,
    required this.model,
    this.middle,
  });
  final StudyController study;
  final DockModel model;

  /// Beside the page: the teacher's prompt. Narrow windows have the bar.
  final Widget? middle;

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
    final centre = layout.expanded
        ? middle ?? const SizedBox.shrink()
        : AskBar(study: study);
    final move = model.move;
    if (layout.largeText) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!layout.expanded || middle != null) ...[
            centre,
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              back,
              const SizedBox(width: 8),
              if (move != null)
                Expanded(
                  child: _Move(study: study, move: move, expand: true),
                )
              else
                const Spacer(),
            ],
          ),
        ],
      );
    }
    return Row(
      children: [
        back,
        const SizedBox(width: 4),
        Expanded(child: centre),
        if (move != null) ...[
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: layout.compact ? 180 : 240),
            child: _Move(
              study: study,
              move: move,
              icon: layout.size.width >= 360,
            ),
          ),
        ],
      ],
    );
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
        alignment: Alignment.bottomCenter,
        // Under the keyboard there can be less room than three buttons.
        child: SingleChildScrollView(
          reverse: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIconButton(
                Icons.chevron_left,
                label: 'Previous step',
                size: 56,
                onPressed: study.index == 0 ? null : study.previous,
              ),
              TeacherButton(study: study, size: 56),
              if (study.app.services.speech.canSpeak && study.voice.canTalk)
                TalkButton(study: study, size: 56),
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
      ),
    );
  }
}
