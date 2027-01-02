import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../cards/figure_cards.dart';
import '../lesson/knowledge_lines.dart';
import '../lesson/page_reply.dart';
import '../lesson/turn_view.dart';
import '../lesson/turns.dart';
import '../material/material_list.dart';
import '../src/rust/api/types.dart';
import '../papers/add_paper.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import '../widgets/markdown/maths.dart';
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

  /// Wraps the authored recap in the lesson's facts (R22.6).
  final Widget Function(Widget body)? recap;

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

  /// The model's words under a scripted one; nothing without a turn.
  Widget _model(TurnPlace place, {double top = 16, double bottom = 0}) =>
      PageTurn(
        study: study,
        place: place,
        top: top,
        bottom: bottom,
        stored: (messages) => PageReply(messages, study: study),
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

    // Where the comparison starts: the margin's half of it starts there too.
    var compare = 0;
    final children = <Widget>[
      _pad(
        Focus(
          focusNode: titleFocus,
          child: Semantics(
            header: true,
            headingLevel: 1,
            child: Text(
              plainLabel(context, step.title),
              style: context.text.stepTitle,
            ),
          ),
        ),
      ),
      const SizedBox(height: 16),
    ];

    final facts = step.kind == StepKind.recap && study.withTeacher
        ? recap
        : null;
    final line = study.withTeacher && facts == null ? step.opening : null;
    // What the teacher knows of this learner: after the scripted line (R30.U2–
    // U5, U9); what follows the explanation goes at its end.
    if (gated) {
      if (study.withTeacher) {
        children.add(_pad(KnowledgeLead(study: study, step: step)));
      }
      children.add(_pad(PredictionGate(study: study, step: step)));
    } else {
      if (prediction != null) {
        if (study.withTeacher) {
          children.add(_pad(TeacherLineView(prediction.promptMd)));
          children.add(_pad(_model(TurnPlace.opening)));
          children.add(const SizedBox(height: 16));
        }
        compare = children.length;
        children.add(
          _pad(
            _Reveal(
              study: study,
              segmentId: step.segmentId,
              child: PredictionOutcome(
                study: study,
                step: step,
                showOwn: !margin,
              ),
            ),
          ),
        );
        children.add(const SizedBox(height: 24));
      }
      if (facts == null) {
        if (line != null && line.textMd != prediction?.promptMd) {
          children.add(_pad(TeacherLineView(line.textMd)));
        }
        // On a predicted step the greeting stays under the question above.
        if (study.withTeacher && prediction == null) {
          // Without a scripted line to follow, the greeting needs the gap
          // under it that the line would have had.
          children.add(
            _pad(_model(TurnPlace.opening, bottom: line == null ? 20 : 0)),
          );
        }
        if (line != null && line.textMd != prediction?.promptMd) {
          children.add(const SizedBox(height: 20));
        }
        if (step.kind == StepKind.recap && study.withTeacher) {
          children.add(_pad(_model(TurnPlace.closing, top: 0, bottom: 20)));
        }
      }
      if (study.withTeacher) {
        children.add(_pad(KnowledgeLead(study: study, step: step)));
      }
      if (facts == null) {
        children.addAll(
          _explanation(context, media, said: line?.includesBody ?? false),
        );
      } else {
        // Facts, the authored recap, then the hand-off (UX §5.5).
        children.add(
          _pad(
            facts(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The model's close, right under the facts it speaks to.
                  _model(TurnPlace.closing, top: 0, bottom: 24),
                  if (step.bodyMd.trim().isNotEmpty) MarkdownView(step.bodyMd),
                  if (step.sources.isNotEmpty) ...[
                    const SectionTitle('Sources', top: 24),
                    ResourceList(
                      step.sources,
                      lectureId: study.lectureId,
                      segmentId: step.segmentId,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      }
    }

    if (study.withTeacher && !gated) {
      children.add(_pad(KnowledgeEnd(study: study, step: step)));
    }
    children.add(
      _pad(
        StepMaterialRow(
          step: MaterialStep(
            seriesId: study.seriesId,
            lectureId: study.lectureId,
            stepId: step.segmentId,
            stepNumber: step.number,
          ),
        ),
      ),
    );

    Widget stacked(List<Widget> parts) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: parts);
    if (!margin) return stacked(children);
    Widget beside(List<Widget> parts, List<Widget> aside) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: column, child: stacked(parts)),
        const SizedBox(width: 24),
        SizedBox(
          width: marginWidth,
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: 'Margin',
            child: stacked(aside),
          ),
        ),
      ],
    );
    final own = !gated && prediction?.text != null
        ? YouPredicted(prediction: prediction!)
        : null;
    final tools = [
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
    ];
    if (own == null) return beside(children, tools);
    return stacked([
      beside(children.sublist(0, compare), tools),
      beside(children.sublist(compare), [own]),
    ]);
  }

  /// [_content], or what stands for it: nothing while the check is offered
  /// or being tried, one closed row once it was right (U3). A step with a
  /// prediction is never held back.
  List<Widget> _explanation(
    BuildContext context,
    MediaView? media, {
    required bool said,
  }) {
    final known = study.knowledge.of(step.segmentId);
    final quiz = known == null ? null : study.knowledge.checkFirst(known.plan);
    if (known == null || !known.plan.checkFirst || quiz == null) {
      return _content(context, media, said: said);
    }
    final answered = study.quizState(quiz).verdictFor(quiz) != null;
    final check = [
      if (known.trying == true)
        _pad(
          Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: QuizQuestion(
              study: study,
              quiz: quiz,
              heading: 'The check, first',
            ),
          ),
        ),
    ];
    if (known.folded) {
      return [
        ...check,
        _pad(
          Disclosure(
            title: 'Show the explanation',
            open: known.unfolded,
            onToggle: () {
              known.unfolded = !known.unfolded;
              study.notify();
            },
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _content(context, media, said: said),
              ),
            ),
          ),
        ),
      ];
    }
    // Answered without being asked first, or wrong: as usual.
    final held = known.trying != false && !answered;
    return [...check, if (!held) ..._content(context, media, said: said)];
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
    // The figures the course put on this step stay, whoever says the words.
    final figures = [
      for (final card in step.figures)
        _pad(
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: PanelType(child: courseFigure(study, card)),
          ),
        ),
    ];
    final body = [
      if (!said && step.bodyMd.trim().isNotEmpty) _md(context, step.bodyMd),
      ...figures,
    ];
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
                if (step.paper case final paper?) ...[
                  const SizedBox(height: 8),
                  AppButton(
                    'Read the paper',
                    kind: ButtonKind.outlined,
                    onPressed: () => readPaper(
                      context,
                      paper,
                      lectureId: study.lectureId,
                      segmentId: step.segmentId,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      'Opens beside your teacher.',
                      if ((paper.section ?? step.paperSection)
                          case final section?)
                        "${_where(section)} is where this step's idea is.",
                    ].join(' '),
                    style: context.text.small.copyWith(
                      color: context.colors.ink3,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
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
          ...figures,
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

/// Brings the comparison into view after a prediction is revealed: the content
/// it replaced was taller, so it would otherwise start above the screen.
class _Reveal extends StatefulWidget {
  const _Reveal({
    required this.study,
    required this.segmentId,
    required this.child,
  });
  final StudyController study;
  final String segmentId;
  final Widget child;

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> {
  @override
  void initState() {
    super.initState();
    if (widget.study.reveal != widget.segmentId) return;
    widget.study.reveal = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) revealInPage(context);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// "p. 4" as written; a bare section number reads as "§3.2".
String _where(String section) =>
    RegExp(r'^\d').hasMatch(section) ? '§$section' : section;

class ResourceList extends StatelessWidget {
  const ResourceList(
    this.resources, {
    super.key,
    this.lectureId,
    this.segmentId,
  });
  final List<ResourceView> resources;

  /// Where the list stands, for the paper's record of it.
  final String? lectureId, segmentId;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final r in resources)
          if (r.paper case final paper?)
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _link(app, r),
                  ),
                ),
                AppButton(
                  'Read',
                  semanticLabel: 'Read ${r.title}',
                  onPressed: () => readPaper(
                    context,
                    paper,
                    lectureId: lectureId,
                    segmentId: segmentId,
                  ),
                ),
              ],
            )
          else
            _link(app, r),
      ],
    );
  }
}

Widget _link(AppController app, ResourceView r) => LinkText(
  [
    r.title,
    [r.authors, r.year?.toString()].whereType<String>().join(', '),
  ].where((s) => s.isNotEmpty).join(' · '),
  external: r.url != null,
  onTap: r.url == null ? null : () => app.services.openUrl(r.url!),
);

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
