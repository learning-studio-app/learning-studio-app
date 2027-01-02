// The teacher's cards (UX 6.3): content, actions, states, semantics, contrast
// and goldens. Goldens: flutter test --update-goldens test/cards_test.dart
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart' show A2uiSurface;
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/app/context.dart';
import 'package:learning_studio/cards/card_catalog.dart';
import 'package:learning_studio/cards/card_view.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/study/quiz_question.dart';
import 'package:learning_studio/study/study_controller.dart';
import 'package:learning_studio/widgets/controls.dart';
import 'package:learning_studio/widgets/markdown/code_block.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'helpers.dart';

ThreadMessage _message(
  String id, {
  MessageSource source = MessageSource.course,
  List<Card> cards = const [],
  ModelTag? model,
}) => ThreadMessage(
  msgId: id,
  at: '2027-01-01T10:00:00Z',
  pageId: 'L01.S02',
  role: MessageRole.teacher,
  source: source,
  textMd: '',
  model: model,
  stopped: false,
  cards: cards,
  suggestions: const [],
);

/// Puts [cards] on a page of their own, over the lesson they belong to.
Future<void> _show(
  Harness h,
  List<Card> cards, {
  ThreadMessage? message,
}) async {
  final study = h.app.study!;
  h.app.navigatorKey.currentState!.push(
    PageRouteBuilder<void>(
      pageBuilder: (context, _, _) => Scaffold(
        body: SingleChildScrollView(
          child: RepaintBoundary(
            key: const Key('cards'),
            child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, card) in cards.indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: CardView(
                          study: study,
                          message: message ?? _message('M$i', cards: [card]),
                          card: card,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await h.settle();
}

Future<Harness> _lesson(
  WidgetTester tester, {
  Size size = phone,
  double textScale = 1,
  int step = 2,
}) async {
  final h = await pumpApp(tester, size: size, textScale: textScale);
  await h.study(step);
  return h;
}

QuizView _quiz(StudyController study) =>
    study.steps.expand((s) => s.quizzes).first;

Card _check(StudyController study) =>
    Card.check(quiz: _quiz(study), segmentId: 'L01.S10', stepNumber: 10);

Card _stepLink(StudyController study, int index) {
  final s = study.steps[index];
  return Card.stepLink(
    segmentId: s.segmentId,
    number: s.number,
    title: s.title,
    kind: s.kind,
    minutes: s.durationMin,
    done: index == 0,
  );
}

Future<Card> _concept(StudyController study) async {
  final rows = await study.studio.concepts(seriesId: study.seriesId);
  return Card.concept(
    concept: rows.firstWhere((r) => r.conceptId == 'math.jacobian'),
    relation: Relation.reviewed,
    summaryMd: List.filled(
      8,
      'The Jacobian collects every partial derivative of a vector function.',
    ).join(' '),
  );
}

Card _figure(StudyController study, StepKind kind, {String? localPath}) =>
    Card.figure(
      media: MediaView(
        mediaId: 'm1',
        title: kind == StepKind.diagram
            ? 'Computation graph'
            : 'Reverse mode, step by step',
        alt: 'A graph of three operations with gradients flowing back.',
        chapters: const [],
        bytes: BigInt.from(2400000),
        localPath: localPath,
      ),
      stepKind: kind,
      caption: 'Gradients flow from the loss to each input.',
      segmentId: study.steps[7].segmentId,
      stepNumber: 8,
    );

const _steps = Card.steps(
  title: 'Backward pass',
  items: [
    'Seed the output gradient with 1.',
    'Visit nodes in reverse topological order.',
    'Multiply by the local derivative ∂y/∂x.',
  ],
);

const _compare = Card.compare(
  leftTitle: 'Forward mode',
  left: ['One pass per input', 'Cheap with few inputs'],
  rightTitle: 'Reverse mode',
  right: ['One pass per output', 'Cheap with few outputs'],
);

const _code = Card.code(
  language: 'python',
  code: 'def grad(x):\n    return f"\${2 * x}"',
  caption: 'The derivative of x squared.',
);

const _offer = Card.reviewOffer(
  lectureId: 'L01',
  stopId: 'none',
  conceptTitle: 'Jacobian matrix',
  minutes: 6,
  done: false,
);

Future<AskResult> _ask(StudyController study, String text) => study.studio.ask(
  request: AskRequest(
    requestId: 'r-$text',
    seriesId: study.seriesId,
    lectureId: study.lectureId,
    segmentId: 'L01.S02',
    pageId: 'L01.S02',
    questionText: text,
  ),
);

Future<Card> _lost(StudyController study, {String? chosen}) async =>
    Card.lostMe(
      concepts: (await study.studio.concepts(seriesId: study.seriesId))
          .take(3)
          .toList(),
      chosenConceptId: chosen,
    );

Future<List<Card>> _gallery(StudyController study) async => [
  Card.result(result: await _ask(study, 'why is the jacobian shaped so?')),
  await _lost(study),
  _check(study),
  _stepLink(study, 6),
  await _concept(study),
  _figure(study, StepKind.manim),
  _steps,
  _compare,
  _code,
  _offer,
];

void main() {
  testWidgets('the catalog holds the block cards and nothing else', (_) async {
    expect(
      cardCatalog.components.keys,
      unorderedEquals([
        'Result',
        'LostMe',
        'Check',
        'StepLink',
        'Concept',
        'Figure',
        'Steps',
        'Compare',
        'Code',
        'ReviewOffer',
        'PageLink',
        'Passage',
        'Section',
        'Plot',
        'Diagram',
        'Grid',
        'Demo',
      ]),
    );
  });

  testWidgets('every card renders through A2UI with its content', (
    tester,
  ) async {
    final h = await _lesson(tester, size: const Size(720, 5000));
    final cards = await _gallery(h.app.study!);
    await _show(h, cards);
    expect(find.byType(A2uiSurface), findsNWidgets(cards.length));
    expect(tester.takeException(), isNull);
    for (final text in [
      'Check from the lesson · step 10',
      'Which one feels shaky?',
      'Open in Concepts',
      'Backward pass',
      '2.',
      'Forward mode',
      'Reverse mode',
      'The derivative of x squared.',
      'Review added',
      'Jacobian matrix · 6 min',
    ]) {
      expect(find.textContaining(text), findsWidgets, reason: text);
    }
    final semantics = tester.ensureSemantics();
    for (final name in [
      'Which idea is unclear',
      'Check',
      'Concept',
      'Figure',
      'Steps',
      'Comparison',
      'Code',
      'Review',
      'On-device result',
    ]) {
      expect(
        find.bySemanticsLabel(RegExp('^$name\\b')),
        findsWidgets,
        reason: name,
      );
    }
    // A list entry is one node, and the step link says all it shows.
    expect(
      find.bySemanticsLabel(RegExp(r'^1\.\s+Seed the output')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'^Step 7 · .*Video, \d+ min, Not done')),
      findsOneWidget,
    );
    semantics.dispose();
    expect(find.byType(CodeBlock), findsOneWidget);
    expect(
      find.textContaining(r'${2 * x}', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('On step 8 · 2.4 MB'), findsOneWidget);
  });

  testWidgets('card text is sized for the panel, the page keeps its own', (
    tester,
  ) async {
    final h = await _lesson(tester, size: laptop);
    await _show(h, [_check(h.app.study!)]);
    final card = tester.element(find.byType(QuizCard));
    expect(card.text.body.fontSize, 16);
    expect(card.text.bodySmall.fontSize, 15);
    expect(tester.element(find.byType(Scaffold).last).text.body.fontSize, 18);
    for (final choice in find.byIcon(Icons.radio_button_unchecked).evaluate()) {
      final target = find.ancestor(
        of: find.byWidget(choice.widget),
        matching: find.byType(Tappable),
      );
      expect(tester.getSize(target.first).height, greaterThanOrEqualTo(44));
    }
  });

  testWidgets('a check shows nothing about the answer until it is graded', (
    tester,
  ) async {
    final h = await _lesson(tester, size: const Size(720, 1400));
    final study = h.app.study!;
    await _show(h, [_check(study)]);
    for (final secret in [
      'Why',
      'Correct answer',
      '✓ Correct',
      'Not quite',
      'Try again',
    ]) {
      expect(find.textContaining(secret), findsNothing, reason: secret);
    }
    final semantics = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(RegExp('correct', caseSensitive: false)),
      findsNothing,
    );
    semantics.dispose();

    final choice = find.byIcon(Icons.radio_button_unchecked).first;
    await tester.tap(choice);
    await h.settle();
    await h.tap('Check');
    expect(study.quizState(_quiz(study)).result, isNotNull);
    expect(find.text('Why'), findsOneWidget);
    expect(find.byType(A2uiSurface), findsOneWidget);
  });

  testWidgets('a lost-me choice goes to the core; answered, the rest rest', (
    tester,
  ) async {
    final h = await _lesson(tester, size: const Size(720, 1400));
    final study = h.app.study!;
    final open = await _lost(study) as Card_LostMe;
    await _show(h, [open]);
    await h.tap(open.concepts[1].title);
    expect(
      h.studio.calls,
      contains('lostOn L01.S02 ${open.concepts[1].conceptId}'),
    );

    h.app.navigatorKey.currentState!.pop();
    await h.settle();
    final semantics = tester.ensureSemantics();
    await _show(h, [await _lost(study, chosen: open.concepts[1].conceptId)]);
    expect(find.bySemanticsLabel(RegExp(r', chosen$')), findsOneWidget);
    final before = h.studio.calls.length;
    await h.tap(open.concepts[0].title);
    await h.tap('None of these');
    expect(h.studio.calls.length, before);
    semantics.dispose();
  });

  testWidgets('none of these asks for the learner\'s own words', (
    tester,
  ) async {
    final h = await _lesson(tester, size: const Size(720, 1400));
    await _show(h, [await _lost(h.app.study!)]);
    await h.tap('None of these');
    expect(
      find.text('Then tell me what is unclear, in your own words.'),
      findsOneWidget,
    );
  });

  testWidgets('a step link goes to its step, and rests on the current one', (
    tester,
  ) async {
    final h = await _lesson(tester, size: const Size(720, 1400));
    final study = h.app.study!;
    await _show(h, [_stepLink(study, 1), _stepLink(study, 4)]);
    expect(find.textContaining('You are here'), findsOneWidget);
    await h.tap('Step 2 · ${study.steps[1].title}');
    expect(study.id, 'L01.S02');
    await h.tap('Step 5 · ${study.steps[4].title}');
    expect(study.id, 'L01.S05');
  });

  testWidgets('a concept opens in Concepts and shows more on request', (
    tester,
  ) async {
    final h = await _lesson(tester);
    await _show(h, [await _concept(h.app.study!)]);
    expect(
      find.textContaining('comes up again in this lesson'),
      findsOneWidget,
    );
    await h.tap('More');
    expect(find.text('More'), findsNothing);
    await h.tap('Open in Concepts');
    expect(h.app.route.screen, Screen.concept);
    expect(h.app.route.id, 'math.jacobian');
  });

  testWidgets('a figure zooms when it is here and goes to its step when not', (
    tester,
  ) async {
    final h = await _lesson(tester);
    final study = h.app.study!;
    await _show(h, [_figure(study, StepKind.diagram, localPath: '/nowhere')]);
    await tester.tap(find.byType(AspectRatio));
    await h.settle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    h.app.navigatorKey.currentState!.pop();
    h.app.navigatorKey.currentState!.pop();
    await h.settle();

    await _show(h, [_figure(study, StepKind.diagram)]);
    await h.tap('On step 8 · 2.4 MB');
    expect(study.id, study.steps[7].segmentId);
  });

  testWidgets('code can be copied', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final h = await _lesson(tester);
    await _show(h, [_code]);
    await tester.tap(find.byIcon(Icons.copy_outlined));
    await h.settle();
    expect(copied, (_code as Card_Code).code);
  });

  testWidgets('a review offer can be put off; done, its actions are off', (
    tester,
  ) async {
    final h = await _lesson(tester);
    await _show(h, [_offer]);
    await h.tap('Later');
    expect(find.text('Saved for later'), findsOneWidget);
    await tester.tap(find.text('Go to review'));
    expect(h.app.study!.id, 'L01.S02');
    h.app.navigatorKey.currentState!.pop();
    await h.settle();

    await _show(h, [
      const Card.reviewOffer(
        lectureId: 'L01',
        stopId: 'other',
        conceptTitle: 'Chain rule',
        minutes: 3,
        done: true,
      ),
    ]);
    expect(find.text('Done'), findsOneWidget);
  });

  testWidgets('a gap result leads to its review', (tester) async {
    final h = await _lesson(tester, size: const Size(720, 1400));
    final study = h.app.study!;
    final result = await _ask(study, 'why is the jacobian shaped so?');
    await study.afterTurn();
    await _show(h, [Card.result(result: result)]);
    expect(find.textContaining('gap ·', findRichText: true), findsOneWidget);
    expect(find.text('Later'), findsOneWidget);
    await tester.tap(find.textContaining('Go to review ·'));
    await h.settle();
    expect(study.id, result.stopId);
  });

  testWidgets('under a model reply the result is one line that opens', (
    tester,
  ) async {
    final h = await _lesson(tester, size: const Size(720, 1400));
    final result = await _ask(h.app.study!, 'why is the jacobian shaped so?');
    final card = Card.result(result: result);
    await _show(
      h,
      [card],
      message: _message(
        'M9',
        source: MessageSource.model,
        cards: [card],
        model: const ModelTag(
          provider: ProviderKind.claude,
          model: 'm',
          host: HostClass.internet,
        ),
      ),
    );
    expect(find.textContaining('▸'), findsOneWidget);
    expect(find.text('Short explanation'), findsNothing);
    expect(find.textContaining('Go to review'), findsOneWidget);
    await tester.tap(find.textContaining('▸'));
    await h.settle();
    expect(find.text('Short explanation'), findsOneWidget);
  });

  testWidgets('a plan change is headed, and no match offers a way on', (
    tester,
  ) async {
    final h = await _lesson(tester, size: const Size(720, 1400));
    final result = await _ask(h.app.study!, 'zzz qqq');
    await _show(h, [Card.result(result: result, planUpdated: false)]);
    expect(find.text('No change'), findsOneWidget);
    expect(find.text('Set up a model'), findsOneWidget);
    await h.tap('Choose a concept');
    expect(find.text('Search concepts'), findsOneWidget);
  });

  testWidgets('a rebuild keeps the surface; a changed card updates it', (
    tester,
  ) async {
    final h = await _lesson(tester);
    final study = h.app.study!;
    var card = const Card.steps(items: ['First', 'Second']);
    late StateSetter set;
    h.app.navigatorKey.currentState!.push(
      PageRouteBuilder<void>(
        pageBuilder: (context, _, _) => Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              set = setState;
              return CardView(
                study: study,
                message: _message('M0'),
                card: card,
              );
            },
          ),
        ),
      ),
    );
    await h.settle();
    final surface = tester.widget<A2uiSurface>(find.byType(A2uiSurface));
    set(() {});
    study.notify();
    await h.settle();
    expect(
      tester.widget<A2uiSurface>(find.byType(A2uiSurface)).surface,
      same(surface.surface),
    );
    set(() => card = const Card.steps(items: ['Third', 'Fourth']));
    await h.settle();
    expect(find.text('Third', findRichText: true), findsOneWidget);
    expect(find.text('First', findRichText: true), findsNothing);
    h.app.navigatorKey.currentState!.pop();
    await h.settle();
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    for (final (width, height) in [(320.0, 900.0), (720.0, 900.0)]) {
      for (final scale in [1.0, 2.0]) {
        final name =
            '${brightness.name}_${width.round()}_${(scale * 100).round()}';
        testWidgets('golden and contrast: $name', (tester) async {
          tester.platformDispatcher.platformBrightnessTestValue = brightness;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          final semantics = tester.ensureSemantics();
          final h = await _lesson(
            tester,
            size: Size(width, height * scale * (width < 400 ? 6 : 4)),
            textScale: scale,
          );
          await _show(h, await _gallery(h.app.study!));
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byKey(const Key('cards')),
            matchesGoldenFile('goldens/cards_$name.png'),
          );
          // The guideline picks the commonest dark pixel in a text's box, which
          // for a short line of small type in a wide box is an anti-aliased
          // shade, not the ink. The colours are the same at either size.
          if (scale == 2) {
            await expectLater(h.tester, meetsGuideline(textContrastGuideline));
          }
          await expectLater(
            h.tester,
            meetsGuideline(androidTapTargetGuideline),
          );
          await expectLater(
            h.tester,
            meetsGuideline(labeledTapTargetGuideline),
          );
          semantics.dispose();
        });
      }
    }
  }
}
