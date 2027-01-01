// The ways into a paper from a course (UX §7.9.1).
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'papers_helpers.dart';

const _paper = PaperRef(
  resourceId: 'R1',
  title: 'Attention Is All You Need',
  url: 'https://arxiv.org/abs/1706.03762',
  section: '3.2',
);

/// The fake's course, with its papers marked as the core marks them.
class _Studio extends FakeStudio {
  PaperRef ref = _paper;

  ResourceView _mark(ResourceView r) => ResourceView(
    title: r.title,
    kind: r.kind,
    authors: r.authors,
    year: r.year,
    url: r.url,
    paper: r.kind == 'paper' ? ref : null,
  );

  @override
  Future<ConceptDetail> conceptDetail({
    required String seriesId,
    required String conceptId,
  }) async {
    final d = await super.conceptDetail(
      seriesId: seriesId,
      conceptId: conceptId,
    );
    return ConceptDetail(
      row: d.row,
      summaryMd: d.summaryMd,
      prerequisites: d.prerequisites,
      dependents: d.dependents,
      resources: [
        const ResourceView(title: 'A blog post', kind: 'doc', url: 'https://x'),
        _mark(
          const ResourceView(
            title: 'The paper',
            kind: 'paper',
            url: 'https://arxiv.org/abs/1706.03762',
          ),
        ),
      ],
      openGapId: d.openGapId,
    );
  }

  @override
  Future<LectureView> lectureView({
    required String seriesId,
    required String lectureId,
  }) async {
    final v = await super.lectureView(seriesId: seriesId, lectureId: lectureId);
    return LectureView(
      seriesId: v.seriesId,
      lectureId: v.lectureId,
      number: v.number,
      title: v.title,
      shortTitle: v.shortTitle,
      durationMin: v.durationMin,
      status: v.status,
      addedMin: v.addedMin,
      pendingReviewMin: v.pendingReviewMin,
      objectives: v.objectives,
      items: [
        for (final item in v.items)
          switch (item) {
            TimelineItem_Step(:final field0)
                when field0.kind == StepKind.paper =>
              TimelineItem.step(_withPaper(field0)),
            _ => item,
          },
      ],
      resumeIndex: v.resumeIndex,
      nextLectureId: v.nextLectureId,
    );
  }

  StepView _withPaper(StepView s) => StepView(
    segmentId: s.segmentId,
    number: s.number,
    kind: s.kind,
    title: s.title,
    startMin: s.startMin,
    durationMin: s.durationMin,
    objectiveId: s.objectiveId,
    done: s.done,
    bodyMd: s.bodyMd,
    attribution: s.attribution,
    paperSection: s.paperSection,
    paper: ref,
    sources: s.sources,
    media: s.media,
    prediction: s.prediction,
    quizzes: s.quizzes,
    exercise: s.exercise,
    concepts: s.concepts,
    noteCount: s.noteCount,
    opening: s.opening,
    replyCount: s.replyCount,
  );
}

Future<int> _paperStep(FakeStudio studio) async {
  final view = await studio.lectureView(seriesId: 's', lectureId: 'L01');
  return [
    for (final item in view.items)
      if (item case TimelineItem_Step(:final field0)
          when field0.kind == StepKind.paper)
        field0.number,
  ].first;
}

Finder get _button => find.text('Read the paper');

void main() {
  setUpAll(startPdfium);

  testWidgets('a paper step opens its paper, and fetches it the first time', (
    tester,
  ) async {
    final studio = _Studio();
    final number = await _paperStep(studio);
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.study(number);
    expect(
      find.text(
        "Opens beside your teacher. §3.2 is where this step's idea is.",
      ),
      findsOneWidget,
    );
    studio.holdAdd = true;
    await tester.ensureVisible(_button);
    await h.settle();
    await tester.tap(_button);
    await h.pumpPdf();
    expect(find.text('Downloading PDF · 1.2 of 2.2 MB'), findsOneWidget);
    // No field: the course has named the paper.
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      ),
      findsNothing,
    );
    studio.releaseAdd();
    await h.pumpPdf(() => h.app.route.screen == Screen.paper);
    await h.pumpPdf(() => h.pdf.ready);
    expect(studio.calls, contains('addPaper PaperInput_Course'));

    await h.leave();
    expect(h.app.route.screen, Screen.study);
    await tester.ensureVisible(_button);
    await h.settle();
    studio.ref = const PaperRef(
      title: 'Attention Is All You Need',
      savedPaperId: 'arxiv-1706.03762',
    );
    await tester.tap(_button);
    await h.pumpPdf(() => h.app.route.screen == Screen.paper);
    await h.pumpPdf(() => h.pdf.ready);
    expect(find.byType(Dialog), findsNothing);
    await h.leave();
  });

  testWidgets('offline, a paper not yet saved says so', (tester) async {
    final studio = _Studio()
      ..addProblem = const PaperProblem(kind: PaperProblemKind.offline);
    final number = await _paperStep(studio);
    final h = await pumpApp(tester, size: phone, studio: studio);
    await h.study(number);
    await h.tap('Read the paper');
    expect(find.textContaining("You're offline."), findsOneWidget);
    expect(find.text('Choose a PDF file'), findsOneWidget);
    expect(h.app.route.screen, Screen.study);
  });

  testWidgets('a concept offers Read on its paper rows only', (tester) async {
    final studio = _Studio();
    final h = await pumpApp(tester, size: phone, studio: studio);
    const concept = 'math.vectors_matrices';
    h.app.push(Screen.concept, concept);
    await h.settle();
    await tester.ensureVisible(find.text('Read'));
    await h.settle();
    expect(find.text('Read'), findsOneWidget);
    await tester.tap(find.text('Read'));
    await h.pumpPdf(() => h.app.route.screen == Screen.paper);
    await h.pumpPdf(() => h.pdf.ready);
    await h.leave();
    expect(h.app.route.screen, Screen.concept);
  });

  testWidgets('the fake marks course papers as the core does', (tester) async {
    final studio = FakeStudio();
    final number = await _paperStep(studio);
    Future<StepView> step() async {
      final view = await studio.lectureView(
        seriesId: 'llm-research-engineer-2027',
        lectureId: 'L01',
      );
      return view.items
          .map((i) => i.field0)
          .whereType<StepView>()
          .firstWhere((s) => s.number == number);
    }

    final paper = (await step()).paper!;
    expect(paper.savedPaperId, isNull);
    await studio
        .addPaper(
          addId: 'a',
          input: PaperInput.course(
            seriesId: 'llm-research-engineer-2027',
            lectureId: 'L01',
            segmentId: (await step()).segmentId,
            paper: paper,
          ),
        )
        .drain<void>();
    final saved = (await step()).paper!.savedPaperId!;
    expect(studio.paperRecords[saved]!.usedIn.single.stepNumber, number);
  });
}
