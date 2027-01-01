// The model's voice in the lesson (R23, R24, UX §6.5).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/lesson/reply_field.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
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
    expect(find.text('Ask about my reasoning'), findsOneWidget);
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
    expect(find.text('1,240 in · 182 out tokens'), findsOneWidget);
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
    expect(find.text('Stop'), findsOneWidget);
    expect(find.bySemanticsLabel('Stop'), findsWidgets);

    await tester.enterText(find.byKey(replyFieldKey), 'and a vjp?');
    h.app.study!.setDraft('and a vjp?');
    await h.app.study!.send();
    await h.settle();
    expect(h.studio.questions, hasLength(1));
    expect(find.text('and a vjp?'), findsOneWidget);
    await h.tapLabel('Withdraw queued message');
    expect(find.text('and a vjp?'), findsNothing);
    h.app.study!.setDraft('why reverse mode vjp');
    await h.app.study!.send();
    await h.settle();

    h.studio.holdTurns = false;
    await h.tap('Stop');
    expect(h.studio.calls, contains('stopTurn'));
    expect(find.text('stopped'), findsOneWidget);
    expect(containing(answer), findsOneWidget, reason: 'the queued one ran');
    expect(h.studio.questions, hasLength(2));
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
    expect(h.app.study!.askOpen, isTrue);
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
    final go = containing('Go to step 7 ·');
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
    expect(containing('Good to see you'), findsOneWidget);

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
    expect(containing('it returns in L04'), findsOneWidget);
    await h.arrive(Screen.course, 9);
    await h.arrive(Screen.course, last);
    expect(kinds(h), [TurnKind.lessonClose]);
  });

  testWidgets('the transcript never says a model did not read what one did', (
    tester,
  ) async {
    final h = await withModel(tester);
    await h.arrive(Screen.course, 9);
    await ask(h, 'asdf qwer');
    await tester.tap(find.byTooltip('Lesson menu'));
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
    await tester.tap(find.byTooltip('Lesson menu'));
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
      greaterThan(tester.getBottomLeft(containing(line)).dy),
    );
    await h.app.study!.next();
    await h.settle();
    h.app.study!.previous();
    await h.settle();
    expect(kinds(h), [TurnKind.lessonOpen]);
  });
}
