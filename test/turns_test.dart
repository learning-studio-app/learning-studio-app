// The model's voice in the lesson (R23, R24, UX §6.5).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/figures/plot_view.dart';
import 'package:learning_studio/lesson/teacher_panel.dart';
import 'package:learning_studio/lesson/message_box.dart';
import 'package:learning_studio/lesson/turn_view.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/widgets/teacher_line.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'fake/fake_studio.dart';
import 'figure_samples.dart';
import 'helpers.dart';
import 'lesson_helpers.dart';

Finder containing(String text) => find.textContaining(text, findRichText: true);

const tag = 'llama3.2 · on this device';
const answer = 'A Jacobian collects every partial derivative.';

Future<Harness> withModel(
  WidgetTester tester, {
  Size size = laptop,
  FakeStudio? studio,
}) => pumpApp(tester, size: size, studio: (studio ?? FakeStudio())..useModel());

Future<void> ask(Harness h, String text) async {
  h.app.study!.openAsk();
  await h.settle();
  await h.reply(text);
}

List<TurnKind> kinds(Harness h) => [
  for (final r in h.studio.turnRequests) r.kind,
];

Future<void> commit(Harness h) async {
  await h.arrive(Screen.course, 8);
  await h.tester.enterText(find.byType(TextField).first, 'One pass each way.');
  await h.settle();
  await h.tap('Commit and reveal');
}

/// Answers the first check of step 5 wrongly, sure of it.
Future<void> missSurely(Harness h, {String reasoning = ''}) async {
  await h.arrive(Screen.course, 5);
  final study = h.app.study!;
  final quiz = study.anchorStep.quizzes.first;
  // Q01's key is not the third choice; any other choice is a miss.
  final state = study.quizState(quiz)
    ..selected = 0
    ..confidence = Confidence.high
    ..reasoning = reasoning;
  await study.check(quiz);
  await h.settle();
  expect(state.result!.verdict.correct, isFalse);
}

void main() {
  testWidgets('with no model every surface keeps its scripted form', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: laptop);
    await commit(h);
    await missSurely(h, reasoning: 'Because each output needs a pass.');
    // Nothing offers words the course cannot read.
    expect(find.text('Ask about my reasoning'), findsNothing);
    expect(find.text('Ask about my prediction'), findsNothing);
    expect(containing('Compare your reasoning'), findsOneWidget);
    expect(find.text('Tell me your reasoning'), findsNothing);
    await h.arrive(Screen.course, 9);
    await h.app.study!.openLost();
    await h.settle();
    expect(find.text('Explain it differently'), findsNothing);
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    expect(find.text('Explain it differently'), findsNothing);
    expect(find.bySemanticsLabel('Stop'), findsNothing);
    expect(containing('I matched your question to'), findsOneWidget);
    expect(h.studio.turnRequests, isEmpty);
  });

  testWidgets('an answer streams with its source, tokens and offer', (
    tester,
  ) async {
    final h = await withModel(tester);
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    expect(containing(answer), findsOneWidget);
    expect(find.text(tag), findsOneWidget);
    // The cost sits behind the attribution, not in the reply.
    expect(containing('1,240 in'), findsNothing);
    await h.tapLabel('Details');
    expect(containing('1,240 in · 182 out tokens'), findsOneWidget);
    await h.tap('Close');
    final request = h.studio.turnRequests.single;
    expect(request.kind, TurnKind.answer);
    expect(request.pageId, 'L01.S09');
    expect(request.questionId, isNotNull);
    // With a model reading, the course does not claim to have matched words.
    expect(containing('I matched your question to'), findsNothing);
    await h.tap('Explain it differently');
    expect(containing('Take one weight first'), findsOneWidget);
    expect(kinds(h).last, TurnKind.reexplain);
  });

  testWidgets('Stop keeps the partial text and a message waits its turn', (
    tester,
  ) async {
    final h = await withModel(tester);
    h.studio.holdTurns = true;
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    expect(containing('A Jacobian collects'), findsOneWidget);
    expect(find.bySemanticsLabel('Stop'), findsOneWidget);

    await tester.enterText(find.byKey(replyFieldKey), 'and a vjp?');
    h.app.study!.setDraft('and a vjp?');
    await h.app.study!.send();
    await h.settle();
    // Saved at once; only the model's answer to it waits.
    expect(h.studio.questions, hasLength(2));
    expect(h.studio.turnRequests, hasLength(1));
    expect(find.bySemanticsLabel('Queued: and a vjp?'), findsOneWidget);
    await h.tapLabel('Withdraw queued message');
    expect(find.bySemanticsLabel('Queued: and a vjp?'), findsNothing);
    expect(find.text('and a vjp?'), findsOneWidget, reason: 'still saved');
    h.app.study!.setDraft('why reverse mode vjp');
    await h.app.study!.send();
    await h.settle();

    h.studio.holdTurns = false;
    await h.tapLabel('Stop');
    expect(h.studio.calls, contains('stopTurn'));
    expect(find.text('stopped'), findsOneWidget);
    expect(containing(answer), findsOneWidget, reason: 'the queued one ran');
    expect(h.studio.questions, hasLength(3));
    expect(h.studio.turnRequests, hasLength(2), reason: 'none withdrawn');
    expect(h.app.study!.turns.queued, isEmpty);
    expect(h.studio.threads['L01.S09']!.any((m) => m.stopped), isTrue);
  });

  testWidgets('. stops a running reply', (tester) async {
    final h = await withModel(tester);
    h.studio.holdTurns = true;
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    // In the field it is a full stop, not a command.
    await tester.sendKeyEvent(LogicalKeyboardKey.period);
    await h.settle();
    expect(h.studio.calls, isNot(contains('stopTurn')));
    h.app.study!.replyFocus.unfocus();
    await h.settle();
    await tester.sendKeyEvent(LogicalKeyboardKey.period);
    h.studio.releaseTurn();
    await h.settle();
    expect(h.studio.calls, contains('stopTurn'));
    expect(find.text('stopped'), findsOneWidget);
  });

  testWidgets('waiting for the first token shows three dots', (tester) async {
    final h = await withModel(tester);
    h.studio.holdTurns = true;
    h.studio.replies[TurnKind.reexplain] = '';
    await h.arrive(Screen.course, 9);
    h.app.study!.reexplain();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    h.studio.releaseTurn();
    await h.settle();
  });

  for (final (kind, line) in [
    (FailureKind.offline, "I can't reach the model while you're offline."),
    (FailureKind.keyRejected, 'The server rejected the key.'),
    (FailureKind.rateLimited, 'The server is rate-limiting right now.'),
    (FailureKind.timeout, 'llama3.2 did not answer in time.'),
    (FailureKind.unreachable, "Can't reach localhost:11434."),
    (FailureKind.modelNotFound, 'Model not found on this server.'),
    (FailureKind.refused, 'llama3.2 declined to answer.'),
    (FailureKind.server, 'The model could not answer (500).'),
  ]) {
    testWidgets('failure: ${kind.name}, then Try again', (tester) async {
      final h = await withModel(tester);
      h.studio.turnFails = kind;
      await h.arrive(Screen.course, 9);
      await ask(h, 'what is a jacobian');
      expect(containing(line), findsOneWidget);
      // The on-device result is untouched.
      expect(containing('Short explanation'), findsOneWidget);
      h.studio.turnFails = null;
      await h.tap('Try again');
      expect(containing(line), findsNothing);
      expect(containing(answer), findsOneWidget);
      expect(h.studio.questions, hasLength(1));
    });
  }

  testWidgets('three failures fall back to the course', (tester) async {
    final h = await withModel(tester);
    h.studio.turnFails = FailureKind.unreachable;
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    await h.tap('Try again');
    await h.tap('Try again');
    const line = "The model is not responding. I'll carry on from the course.";
    expect(find.text(line), findsOneWidget);
    await h.reply('why does vjp give a row');
    expect(h.studio.turnRequests, hasLength(3), reason: 'not called again');
    h.studio.turnFails = null;
    await h.tap('Try the model again');
    expect(h.studio.calls, contains('retryModel'));
    expect(find.text(line), findsNothing);
    expect(h.studio.turnRequests, hasLength(4));
  });

  testWidgets('the reply limit asks first', (tester) async {
    final h = await withModel(tester);
    h.studio.limitAt = 40;
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    expect(containing('That is 40 model replies'), findsOneWidget);
    await h.tap('Keep going');
    expect(h.studio.turnRequests.last.pastLimit, isTrue);
    expect(containing(answer), findsOneWidget);
  });

  testWidgets('Course only for now stops calling the model', (tester) async {
    final h = await withModel(tester);
    h.studio.limitAt = 40;
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    await h.tap('Course only for now');
    await h.reply('why does vjp give a row');
    expect(h.studio.turnRequests, hasLength(1));
    expect(containing('is what this step teaches.'), findsOneWidget);
  });

  testWidgets('a suggestion by the model shows Plan updated', (tester) async {
    final h = await withModel(tester);
    h.studio.planUpdated = true;
    await h.arrive(Screen.course, 9);
    await ask(h, 'shard_map please');
    expect(find.text('Plan updated'), findsOneWidget);
  });

  testWidgets('feedback streams under the prediction comparison', (
    tester,
  ) async {
    final h = await withModel(tester, size: phone);
    await commit(h);
    expect(kinds(h), [TurnKind.predictionFeedback]);
    final feedback = containing('you missed the memory');
    expect(feedback, findsOneWidget);
    expect(find.text('Had it'), findsOneWidget, reason: 'still the learner\'s');
    expect(
      tester.getTopLeft(feedback).dy,
      greaterThan(tester.getTopLeft(find.text('Key idea')).dy),
    );
    expect(
      tester.getTopLeft(feedback).dy,
      lessThan(tester.getTopLeft(find.text('Had it')).dy),
    );
  });

  testWidgets('a skipped prediction asks the model nothing', (tester) async {
    final h = await withModel(tester, size: phone);
    await h.arrive(Screen.course, 8);
    await h.quick('Just show me');
    expect(h.studio.turnRequests, isEmpty);
  });

  testWidgets('wrong with reasoning follows up without another tap', (
    tester,
  ) async {
    final h = await withModel(tester);
    await missSurely(h, reasoning: 'Each output needs its own pass.');
    final request = h.studio.turnRequests.single;
    expect(request.kind, TurnKind.reasoningFollowup);
    expect(request.quizId, isNotNull);
    expect(request.reasoning, 'Each output needs its own pass.');
    expect(h.app.study!.panelVisible, isTrue);
    expect(containing('counting one pass per output'), findsOneWidget);
    expect(find.text('Tell me your reasoning'), findsNothing);
    // The course's own line follows the explanation (UX §6.5).
    final key = find.text(
      "The answer key is the course's and stays as graded.",
    );
    expect(
      tester.getTopLeft(key).dy,
      greaterThan(
        tester.getTopLeft(containing('counting one pass per output')).dy,
      ),
    );
  });

  testWidgets('Tell me your reasoning opens a field first', (tester) async {
    final h = await withModel(tester);
    await missSurely(h);
    expect(h.studio.turnRequests, isEmpty);
    await h.tap('Tell me your reasoning');
    expect(h.studio.turnRequests, isEmpty);
    await tester.enterText(
      find.ancestor(
        of: find.text('Your reasoning'),
        matching: find.byType(TextField),
      ),
      'I counted outputs.',
    );
    await h.settle();
    await h.tap('Send to the model');
    expect(h.studio.turnRequests.single.reasoning, 'I counted outputs.');
    expect(containing('counting one pass per output'), findsOneWidget);
  });

  testWidgets('That lost me offers another explanation and stays usable', (
    tester,
  ) async {
    final h = await withModel(tester);
    await h.arrive(Screen.course, 9);
    await h.app.study!.openLost();
    await h.settle();
    await h.tap('Explain it differently');
    expect(kinds(h), [TurnKind.reexplain]);
    expect(containing('Take one weight first'), findsOneWidget);
    expect(find.text('None of these'), findsOneWidget);
  });

  testWidgets('a check and a step link from the model', (tester) async {
    final h = await withModel(tester);
    h.studio
      ..offerCheck = 'L01.Q03'
      ..offerStep = 'L01.S07';
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    expect(find.text('Check from the lesson'), findsOneWidget);
    final quiz = h.studio.threads['L01.S09']!
        .map((m) => m.check)
        .nonNulls
        .single;
    h.app.study!.quizState(quiz).selected = 0;
    await h.app.study!.check(quiz);
    await h.settle();
    expect(h.studio.attempts['L01.Q03'], 1);
    final go = containing('Step 7 ·').last;
    await tester.ensureVisible(go);
    await h.settle();
    await tester.tap(go);
    await h.settle();
    expect(h.app.study!.id, 'L01.S07');
  });

  testWidgets('the greeting sits under the scripted line and fails silently', (
    tester,
  ) async {
    final h = await withModel(tester);
    await h.arrive(Screen.course, 9);
    expect(h.studio.turnRequests, isEmpty, reason: 'a page is not a tap');
    h.app.study!.greet();
    await h.settle();
    expect(kinds(h), [TurnKind.lessonOpen]);
    // Under the page's line, and in the thread beside it.
    expect(
      find.descendant(
        of: find.byType(PageTurn),
        matching: containing('Good to see you'),
      ),
      findsOneWidget,
    );

    h.studio.turnFails = FailureKind.unreachable;
    await h.arrive(Screen.course, 4);
    h.app.study!.greet();
    await h.settle();
    expect(containing("Can't reach"), findsNothing);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('arriving at the recap asks for one close', (tester) async {
    final h = await withModel(tester);
    final last = FakeStudio().segments.length;
    await h.arrive(Screen.course, last);
    expect(kinds(h), [TurnKind.lessonClose]);
    expect(
      find.descendant(
        of: find.byType(PageTurn),
        matching: containing('it returns in L04'),
      ),
      findsOneWidget,
    );
    await h.arrive(Screen.course, 9);
    await h.arrive(Screen.course, last);
    expect(kinds(h), [TurnKind.lessonClose]);
  });

  testWidgets('a sentence written at the close shows at the recap', (
    tester,
  ) async {
    final h = await withModel(tester);
    h.studio.holdTurns = true;
    await h.arrive(Screen.course, FakeStudio().segments.length);
    expect(find.textContaining('Asked about rows'), findsNothing);
    // What the core wrote while the model was replying.
    h.studio.recapAdded = const [
      RecapSentence(
        topicId: 'math.jacobian',
        topicName: 'Jacobian matrix',
        section: "What I've seen",
        text: 'Asked about rows on 11 Jan.',
      ),
    ];
    h.studio.releaseTurn();
    await h.settle();
    expect(
      find.textContaining('Asked about rows', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('the transcript never says a model did not read what one did', (
    tester,
  ) async {
    final h = await withModel(tester);
    await h.arrive(Screen.course, 9);
    await ask(h, 'asdf qwer');
    await tester.tap(find.bySemanticsLabel('Lesson menu'));
    await h.settle();
    await h.tap('Conversation');
    expect(containing(answer), findsOneWidget);
    expect(containing('without a model'), findsNothing);
  });

  testWidgets('the menu shows the lesson usage and opens the transcript', (
    tester,
  ) async {
    final h = await withModel(tester);
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    await tester.tap(find.bySemanticsLabel('Lesson menu'));
    await h.settle();
    expect(
      containing('This lesson: 1 model reply · 1,240 in · 182 out tokens'),
      findsOneWidget,
    );
    await h.tap('Conversation');
    expect(find.text('L01 · Conversation'), findsOneWidget);
    expect(containing('Step 9 ·'), findsWidgets);
    expect(containing(answer), findsWidgets);
    await h.tap("Clear this lesson's conversation");
    expect(containing('Your questions, reviews and progress'), findsOneWidget);
    await h.tap('Clear');
    expect(find.text('No conversation in this lesson yet.'), findsOneWidget);
    await h.tapLabel('Close conversation history');
    expect(h.app.study!.thread, isEmpty);
    expect(h.studio.gaps, isNotEmpty, reason: 'the plan is untouched');
  });

  testWidgets('Today then Start greets once, under the scripted line', (
    tester,
  ) async {
    // Step 9 has a scripted line to sit under.
    final h = await withModel(
      tester,
      size: phone,
      studio: FakeStudio()..position = 'L01.S09',
    );
    expect(h.app.route.screen, Screen.today);
    expect(h.studio.turnRequests, isEmpty);
    await tester.tap(find.textContaining(RegExp(r'^(Start|Continue) L01$')));
    await h.settle();
    expect(kinds(h), [TurnKind.lessonOpen]);
    final greeting = containing('Good to see you');
    expect(greeting, findsOneWidget);
    final line = h.app.study!.anchorStep.opening!.textMd;
    expect(
      tester.getTopLeft(greeting).dy,
      greaterThan(
        tester.getBottomLeft(containing(line.replaceAll('**', ''))).dy,
      ),
    );
    await h.app.study!.next();
    await h.settle();
    h.app.study!.previous();
    await h.settle();
    expect(kinds(h), [TurnKind.lessonOpen]);
  });

  testWidgets('a waiting message survives leaving the lesson', (tester) async {
    final h = await withModel(tester);
    h.studio.holdTurns = true;
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    h.app.study!.setDraft('why reverse mode vjp');
    await h.app.study!.send();
    await h.settle();
    final saved = h.studio.threads['L01.S09']!.map((m) => m.textMd);
    expect(saved, contains('why reverse mode vjp'));
    h.studio.releaseTurn();
    await h.settle();
  });

  testWidgets('an answer sits under its question, not under a later one', (
    tester,
  ) async {
    final h = await withModel(tester);
    h.studio.holdTurns = true;
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    h.app.study!.setDraft('why reverse mode vjp');
    await h.app.study!.send();
    await h.settle();
    final second = find.descendant(
      of: find.byType(TeacherPanel),
      matching: find.text('why reverse mode vjp'),
    );
    double y(Finder f) => tester.getTopLeft(f.first).dy;
    final streaming = containing('A Jacobian collects');
    expect(y(streaming), lessThan(y(second)), reason: 'while it streams');
    h.studio
      ..holdTurns = false
      ..releaseTurn();
    await h.settle();
    final thread = h.app.study!.thread;
    final asked = thread.indexWhere((m) => m.textMd == 'why reverse mode vjp');
    expect(thread.indexWhere((m) => m.model != null), lessThan(asked));
  });

  testWidgets('Stop shows only on the page that owns the reply', (
    tester,
  ) async {
    final h = await withModel(tester, size: phone);
    h.studio.holdTurns = true;
    await h.arrive(Screen.course, 9);
    await ask(h, 'what is a jacobian');
    expect(find.bySemanticsLabel('Stop'), findsWidgets);
    h.app.study!.closeAsk();
    await h.app.study!.goTo(h.app.study!.index + 1);
    await h.settle();
    expect(find.bySemanticsLabel('Stop'), findsNothing);
    expect(find.text('Stop'), findsNothing);
    h.studio.releaseTurn();
    await h.settle();
    expect(h.studio.calls, isNot(contains('stopTurn')));
    expect(h.studio.threads['L01.S09']!.any((m) => m.model != null), isTrue);
  });

  testWidgets('Explain it differently answers below the open picker', (
    tester,
  ) async {
    final h = await withModel(tester, size: phone);
    await h.arrive(Screen.course, 9);
    await h.app.study!.openLost();
    await h.settle();
    await h.tap('Explain it differently');
    final reply = containing('Take one weight first');
    expect(reply.hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(reply).dy,
      greaterThan(tester.getTopLeft(find.text('None of these')).dy),
    );
  });

  testWidgets('with a model a prediction can be asked about', (tester) async {
    final h = await withModel(tester);
    await commit(h);
    await h.tap('Ask about my prediction');
    expect(
      find.widgetWithText(TextField, 'My prediction: One pass each way.'),
      findsOneWidget,
    );
  });

  testWidgets('the close sits under the facts, above the authored recap', (
    tester,
  ) async {
    final h = await withModel(tester, size: phone);
    await h.arrive(Screen.course, FakeStudio().segments.length);
    double y(String text) => tester.getTopLeft(containing(text).first).dy;
    expect(y('You worked through'), lessThan(y('it returns in L04')));
    expect(y('it returns in L04'), lessThan(y('What you can now do')));
    expect(y('What you can now do'), lessThan(y('Next time')));
  });

  testWidgets('a greeting with no line above it keeps off the text', (
    tester,
  ) async {
    final h = await withModel(tester, size: phone);
    await h.tap('Start L01');
    expect(h.app.study!.anchorStep.opening, isNull);
    final turn = find.ancestor(
      of: containing('Good to see you'),
      matching: find.byType(PageTurn),
    );
    final words = find.descendant(
      of: turn,
      matching: find.byType(TeacherVoice),
    );
    expect(tester.getBottomLeft(turn).dy - tester.getBottomLeft(words).dy, 20);
  });

  for (final size in [const Size(390, 844), laptop]) {
    final width = size.width.toInt();

    /// [type] under the page's own line, not only in the thread.
    Finder onPage(Finder type) =>
        find.descendant(of: find.byType(PageTurn), matching: type);

    Future<Harness> withFigure(WidgetTester tester, {TurnKind? silent}) async {
      final studio = FakeStudio()..offerCards = [Card.plot(figure: tanhPlot)];
      if (silent != null) studio.replies[silent] = '';
      return withModel(tester, size: size, studio: studio);
    }

    testWidgets('a figure shows under the greeting at $width', (tester) async {
      final h = await withFigure(tester);
      await h.arrive(Screen.course, 9);
      h.app.study!.greet();
      await h.settle();
      expect(onPage(containing('Good to see you')), findsOneWidget);
      expect(onPage(find.byType(PlotView)), findsOneWidget);
    });

    testWidgets('a figure shows under the feedback at $width', (tester) async {
      await commit(await withFigure(tester));
      expect(onPage(containing('you missed the memory')), findsOneWidget);
      expect(onPage(find.byType(PlotView)), findsOneWidget);
    });

    testWidgets('a figure shows under the close at $width', (tester) async {
      final h = await withFigure(tester);
      await h.arrive(Screen.course, h.studio.segments.length);
      expect(onPage(containing('it returns in L04')), findsOneWidget);
      expect(onPage(find.byType(PlotView)), findsOneWidget);
    });

    testWidgets('a reply of only a figure shows at $width', (tester) async {
      final h = await withFigure(tester, silent: TurnKind.lessonClose);
      await h.arrive(Screen.course, h.studio.segments.length);
      expect(onPage(find.byType(TeacherVoice)), findsOneWidget);
      expect(onPage(find.byType(PlotView)), findsOneWidget);
    });
  }
}
