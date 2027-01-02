import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/figures/figure_card.dart';
import 'package:learning_studio/papers/paper_controller.dart';
import 'package:learning_studio/papers/paper_panel.dart';
import 'package:learning_studio/src/rust/api/types.dart';

import 'figure_samples.dart';
import 'paper_panel_helpers.dart';
import 'papers_helpers.dart';

Future<ConceptRow> _concept(PaperStudio studio) async =>
    (await studio.concepts(seriesId: 'llm-research-engineer')).first;

void main() {
  setUpAll(startPdfium);

  testWidgets('page, section and passage cards move the reader, and back', (
    tester,
  ) async {
    final studio = PaperStudio()
      ..cards = const [
        Card.pageLink(page: 2, label: '§3.2 Attention'),
        Card.section(sectionId: 's3', title: '3 Model', page: 3),
        Card.passage(pinId: 'gone', page: 2, quote: 'We call it attention'),
      ];
    final h = await reader(tester, studio: studio);
    await h.say('Where?');
    await h.press(find.text('p. 2 · §3.2 Attention'));
    await h.pumpPdf(() => h.pdf.page == 2);
    expect(find.text('Back to page 1'), findsOneWidget);
    expect(find.text('You are here'), findsOneWidget);
    await h.press(find.text('Back to page 1'));
    await h.pumpPdf(() => h.pdf.page == 1);
    await h.press(find.text('p. 3 · 3 Model'));
    await h.pumpPdf(() => h.pdf.page == 3);
    await h.press(find.text('p. 2 · ❝ We call it attention'));
    await h.pumpPdf(() => h.pdf.page == 2);
    // The way back is offered for a while.
    await tester.pump(backChipFor);
    await h.leave();
  });

  testWidgets('a concept card says how things stand, and opens it', (
    tester,
  ) async {
    final studio = PaperStudio();
    final row = await _concept(studio);
    studio
      ..reply = 'I looked for course ideas in this passage.'
      ..cards = [
        Card.concept(
          concept: row,
          relation: Relation.assumed,
          summaryMd: '',
          stateWords: 'has gone wrong lately',
        ),
      ];
    final h = await reader(tester, studio: studio, model: null);
    await h.press(find.text('What do I need first?'));
    await h.pumpPdf(() => !h.chat.busy);
    expect(find.text(row.title), findsOneWidget);
    expect(find.text('has gone wrong lately'), findsOneWidget);
    // Closed, it is a row; open, it has its actions.
    expect(find.text('Why this?'), findsNothing);
    await h.press(find.text(row.title));
    expect(find.text('Why this?'), findsOneWidget);
    await h.press(find.text('Open in Concepts'));
    await h.pumpPdf(() => h.app.route.screen == Screen.concept);
    expect(h.app.route.id, row.conceptId);
  });

  testWidgets('paused, an idea is named and nothing is said of the learner', (
    tester,
  ) async {
    final studio = PaperStudio();
    final row = await _concept(studio);
    studio.cards = [
      Card.concept(concept: row, relation: Relation.assumed, summaryMd: ''),
    ];
    final h = await reader(tester, studio: studio, model: null);
    await h.press(find.text('What do I need first?'));
    await h.pumpPdf(() => !h.chat.busy);
    expect(find.text(row.title), findsOneWidget);
    expect(find.text('Why this?'), findsNothing);
    await h.leave();
  });

  testWidgets('steps, compare and code read as in a lesson', (tester) async {
    final studio = PaperStudio()
      ..cards = const [
        Card.steps(items: ['Scale', 'Softmax']),
        Card.code(language: 'py', code: 'x = 1'),
      ];
    final h = await reader(tester, studio: studio);
    await h.say('How?');
    expect(find.text('Softmax'), findsOneWidget);
    expect(find.text('Not run. Copy it to try it yourself.'), findsOneWidget);
    await h.leave();
  });

  testWidgets('figures show beside a paper; a lesson check does not', (
    tester,
  ) async {
    final studio = PaperStudio()
      ..cards = [
        Card.plot(figure: tanhPlot),
        Card.diagram(figure: pipeline),
        const Card.stepLink(
          segmentId: 'L01.S02',
          number: 2,
          title: 'A step of a lesson',
          kind: StepKind.reading,
          minutes: 2,
          done: false,
        ),
      ];
    final h = await reader(tester, studio: studio);
    await h.say('Draw it');
    expect(find.byType(FigureCard), findsNWidgets(2));
    expect(find.textContaining('A step of a lesson'), findsNothing);
    await h.leave();
  });

  testWidgets('a reply with figures is read from its start', (tester) async {
    final studio = PaperStudio()
      ..cards = [Card.plot(figure: tanhPlot), Card.diagram(figure: longFlow)];
    final h = await reader(tester, studio: studio);
    await h.say('Draw it');
    await h.pumpPdf();
    final list = find
        .descendant(
          of: find.byType(PaperThread),
          matching: find.byType(Scrollable),
        )
        .first;
    final at = tester.state<ScrollableState>(list).position;
    expect(at.extentAfter, greaterThan(100), reason: 'longer than the panel');
    final said = find.textContaining('The scale keeps');
    expect(
      tester.getRect(said).top,
      greaterThanOrEqualTo(tester.getRect(list).top - 1),
    );
    expect(said.hitTestable(), findsOneWidget);
    await h.leave();
  });
}
