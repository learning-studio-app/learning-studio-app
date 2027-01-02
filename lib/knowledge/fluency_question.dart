import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import '../widgets/markdown/maths.dart';

/// R30.4: one tap each.
const fluencyChoices = {
  FluencyLevel.new_: 'New to me',
  FluencyLevel.met: "I've met it",
  FluencyLevel.uses: 'I use it',
  FluencyLevel.teaches: 'I could teach it',
};

/// R30.4: the words for what was shown.
const _shown = {
  FluencyLevel.new_: 'getting started',
  FluencyLevel.met: 'knows the basics',
  FluencyLevel.uses: 'uses it well',
  FluencyLevel.teaches: 'deep',
};

/// F1 in a lesson's opening: four chips and **Skip**. Continuing without an
/// answer counts as Skip, which the host reports with `skipFluency`.
class FluencyQuestion extends StatefulWidget {
  const FluencyQuestion({
    super.key,
    required this.seriesId,
    required this.question,
    required this.onDone,
    this.lectureId,
    this.stepId,
    this.onAnswer,
  });

  final String seriesId;

  /// Where it is asked, so that the reply is kept in the conversation.
  final String? lectureId;
  final String? stepId;

  /// `LessonOpening.fluency`; its `areaId` is the subject asked about. A line
  /// other than F1 (**Change it** under M1) is already on screen, so only the
  /// choices show.
  final BeliefLine question;

  /// F2 or F3 to say next; `null` after **Skip**.
  final ValueChanged<BeliefLine?> onDone;

  /// The words of the chip tapped, with the reply to them.
  final void Function(String said, BeliefLine reply)? onAnswer;

  @override
  State<FluencyQuestion> createState() => _FluencyQuestionState();
}

class _FluencyQuestionState extends State<FluencyQuestion> {
  bool _busy = false;

  Future<void> _answer(FluencyLevel? level) async {
    final area = widget.question.areaId;
    if (_busy || area == null) return;
    setState(() => _busy = true);
    final app = AppScope.of(context);
    BeliefLine? reply;
    final done = await app.mutate(() async {
      if (level == null) {
        await app.studio.skipFluency(seriesId: widget.seriesId, areaId: area);
      } else {
        reply = await app.studio.declareFluency(
          seriesId: widget.seriesId,
          areaId: area,
          level: level,
          lectureId: widget.lectureId,
          stepId: widget.stepId,
        );
      }
    }, 'Your answer could not be saved.');
    if (!mounted) return;
    setState(() => _busy = false);
    if (!done) return;
    if (reply case final said?) {
      widget.onAnswer?.call(fluencyChoices[level]!, said);
    }
    widget.onDone(reply);
  }

  @override
  Widget build(BuildContext context) {
    final skip = AppButton('Skip', onPressed: () => _answer(null));
    final chips = [
      for (final MapEntry(:key, :value) in fluencyChoices.entries)
        _Chip(value, onTap: () => _answer(key)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.question.id == LineId.f1) ...[
          Semantics(
            liveRegion: true,
            child: TeacherVoice(
              child: MarkdownView(
                widget.question.text,
                style: voiceStyle(context),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        // The panel is narrow whatever the window is.
        LayoutBuilder(
          builder: (context, room) {
            final narrow = room.maxWidth < 600;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(spacing: 8, children: [...chips, if (!narrow) skip]),
                if (narrow) skip,
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label, {required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tappable(
      onTap: onTap,
      checked: false,
      inGroup: true,
      radius: 24,
      alignment: Alignment.center,
      child: Container(
        constraints: const BoxConstraints(minHeight: 36),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.ruleStrong),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Text(label, style: context.text.label.copyWith(color: c.accent)),
      ),
    );
  }
}

/// **Tell me what you already know**: every subject, none required.
Future<void> showFluencySheet(
  BuildContext context,
  String seriesId,
  List<SubjectFluency> subjects,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 680),
  builder: (context) => _Sheet(seriesId: seriesId, subjects: subjects),
);

class _Sheet extends StatefulWidget {
  const _Sheet({required this.seriesId, required this.subjects});
  final String seriesId;
  final List<SubjectFluency> subjects;

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  late final _declared = {
    for (final s in widget.subjects) s.areaId: s.declared,
  };

  Future<void> _declare(String area, FluencyLevel level) async {
    final app = AppScope.of(context);
    final before = _declared[area]!;
    setState(() => _declared[area] = level);
    final done = await app.mutate(
      () => app.studio.declareFluency(
        seriesId: widget.seriesId,
        areaId: area,
        level: level,
      ),
      'Your answer could not be saved.',
    );
    if (!done && mounted) setState(() => _declared[area] = before);
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + context.bottomInset),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text('What you already know', style: context.text.button),
        ),
        for (final subject in widget.subjects) ...[
          const SizedBox(height: 16),
          Text(plainLabel(context, subject.title), style: context.text.label),
          if (_shown[subject.shown] case final shown?)
            Text('Shown so far: $shown', style: context.text.small),
          const SizedBox(height: 8),
          Segmented<FluencyLevel>(
            options: const {...fluencyChoices, FluencyLevel.unsaid: 'Not sure'},
            value: _declared[subject.areaId],
            onChanged: (level) => _declare(subject.areaId, level),
          ),
        ],
        const SizedBox(height: 16),
        AppButton(
          'Done',
          kind: ButtonKind.filled,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}
