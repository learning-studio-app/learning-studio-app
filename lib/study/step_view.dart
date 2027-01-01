import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import 'exercise_panel.dart';
import 'media_frame.dart';
import 'notes.dart';
import 'prediction_gate.dart';
import 'quiz_question.dart';
import 'study_controller.dart';
import 'study_page.dart';

/// A base step laid out by kind (UX §5.5).
class StepContent extends StatelessWidget {
  const StepContent({
    super.key,
    required this.study,
    required this.step,
    required this.titleFocus,
    required this.inset,
    required this.bleed,
    required this.margin,
    required this.maxMediaWidth,
    required this.height,
    this.recap,
  });

  /// The lesson facts at the top of the recap page (R22.6).
  final Widget? recap;

  final StudyController study;
  final StepView step;
  final FocusNode titleFocus;
  final double inset;
  final bool bleed;
  final bool margin;
  final double maxMediaWidth;
  final double height;

  Widget _pad(Widget child) => Padding(
    padding: EdgeInsets.symmetric(horizontal: inset),
    child: child,
  );

  Widget _md(BuildContext context, String source, {TextStyle? style}) =>
      MarkdownView(source, inset: inset, bleed: bleed, style: style);

  @override
  Widget build(BuildContext context) {
    final column = columnWidthOf(context);
    final gated = step.prediction?.status == PredictionStatus.open;
    final prediction = step.prediction;
    final media = step.media;
    final notes = study.stepNotes;

    final children = <Widget>[
      _pad(
        Focus(
          focusNode: titleFocus,
          child: Semantics(
            header: true,
            headingLevel: 1,
            child: Text(step.title, style: context.text.stepTitle),
          ),
        ),
      ),
      const SizedBox(height: 16),
    ];

    final facts = step.kind == StepKind.recap && study.withTeacher
        ? recap
        : null;
    final line = study.withTeacher && facts == null ? step.opening : null;
    if (gated) {
      children.add(_pad(PredictionGate(study: study, step: step)));
    } else {
      if (prediction != null) {
        if (study.withTeacher) {
          children.add(_pad(TeacherLineView(prediction.promptMd)));
          children.add(const SizedBox(height: 16));
        }
        children.add(
          _pad(PredictionOutcome(study: study, step: step, showOwn: !margin)),
        );
        children.add(const SizedBox(height: 24));
      }
      if (facts != null) {
        children.add(_pad(facts));
        children.add(const SizedBox(height: 24));
      } else if (line != null && line.textMd != prediction?.promptMd) {
        children.add(_pad(TeacherLineView(line.textMd)));
        children.add(const SizedBox(height: 20));
      }
      children.addAll(
        _content(context, media, said: line?.includesBody ?? false),
      );
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    if (!margin) return body;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: column, child: body),
        const SizedBox(width: 24),
        SizedBox(
          width: marginWidth,
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: 'Margin',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppButton(
                    'Add note',
                    icon: Icons.edit_note,
                    onPressed: study.openNote,
                  ),
                ),
                for (final note in notes) ...[
                  NoteCard(study: study, note: note),
                  const SizedBox(height: 8),
                ],
                if (!gated && prediction?.text != null)
                  YouPredicted(prediction: prediction!),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// [said] means the teacher's line already holds the body.
  List<Widget> _content(
    BuildContext context,
    MediaView? media, {
    required bool said,
  }) {
    const gap = SizedBox(height: 16);
    Widget frame() => Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxMediaWidth,
          // Keeps the whole frame in view on short windows.
          maxHeight: context.layout.short
              ? (height - 112).clamp(160, double.infinity)
              : double.infinity,
        ),
        child: MediaFrame(study: study, step: step, bleed: bleed),
      ),
    );
    final body = said || step.bodyMd.trim().isEmpty
        ? const <Widget>[]
        : [_md(context, step.bodyMd)];
    switch (step.kind) {
      case StepKind.reading || StepKind.recap:
        return [...body, ..._sources(context)];
      case StepKind.diagram || StepKind.manim:
        return [
          if (media != null) frame(),
          gap,
          ...body,
          if (media != null) ...[
            if (step.kind == StepKind.manim && media.chapters.isNotEmpty)
              _pad(ChapterList(study: study, step: step)),
            _pad(TextAlternative(study: study, step: step)),
          ],
          ..._sources(context),
        ];
      case StepKind.video:
        return [
          if (media != null) _pad(ClipBlock(study: study, step: step)),
          gap,
          ...body,
        ];
      case StepKind.paper:
        return [
          _pad(Text('In brief', style: context.text.small)),
          const SizedBox(height: 8),
          ...body,
          gap,
          _pad(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (step.paperSection != null)
                  Text(
                    step.paperSection!,
                    style: context.text.small.copyWith(
                      color: context.colors.ink2,
                    ),
                  ),
                if (step.attribution != null)
                  Text(
                    step.attribution!,
                    style: context.text.small.copyWith(
                      color: context.colors.ink3,
                    ),
                  ),
                if (step.sources.any((s) => s.url != null))
                  AppButton(
                    'Open source',
                    kind: ButtonKind.outlined,
                    trailingIcon: Icons.open_in_new,
                    onPressed: () => AppScope.of(context).services.openUrl(
                      step.sources.firstWhere((s) => s.url != null).url!,
                    ),
                  ),
              ],
            ),
          ),
        ];
      case StepKind.quiz:
        return [
          ...body,
          for (var i = 0; i < step.quizzes.length; i++)
            _pad(
              Padding(
                padding: const EdgeInsets.only(bottom: 32),
                child: QuizQuestion(
                  study: study,
                  quiz: step.quizzes[i],
                  number: i + 1,
                  total: step.quizzes.length,
                ),
              ),
            ),
        ];
      case StepKind.exercise:
        return [
          if (step.exercise != null)
            ExercisePanel(study: study, step: step, inset: inset, bleed: bleed),
        ];
      case StepKind.break_:
        return [...body, gap, _pad(BreakTimer(study: study, step: step))];
    }
  }

  List<Widget> _sources(BuildContext context) => step.sources.isEmpty
      ? const []
      : [
          _pad(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionTitle('Sources', top: 24),
                ResourceList(step.sources),
              ],
            ),
          ),
        ];
}

class ResourceList extends StatelessWidget {
  const ResourceList(this.resources, {super.key});
  final List<ResourceView> resources;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final r in resources)
          LinkText(
            [
              r.title,
              [r.authors, r.year?.toString()].whereType<String>().join(', '),
            ].where((s) => s.isNotEmpty).join(' · '),
            external: r.url != null,
            onTap: r.url == null ? null : () => app.services.openUrl(r.url!),
          ),
      ],
    );
  }
}

class BreakTimer extends StatelessWidget {
  const BreakTimer({super.key, required this.study, required this.step});
  final StudyController study;
  final StepView step;

  @override
  Widget build(BuildContext context) {
    final state = study.breakTimer(step);
    final over = state.started && state.remaining == 0;
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          over ? 'Break over' : timecode(state.remaining),
          style: context.text.code.copyWith(fontSize: 32, height: 1.4),
        ),
        if (!over)
          AppButton(
            state.running ? 'Pause' : 'Start',
            kind: ButtonKind.outlined,
            onPressed: () => study.toggleBreak(step),
          ),
      ],
    );
  }
}
