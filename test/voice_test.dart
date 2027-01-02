// R27: voice in the lesson, driven through the fake device speech.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/lesson/message_box.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/voice/speech_io.dart';
import 'package:learning_studio/voice/spoken_form.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_speech_io.dart';
import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'math_text_test.dart' show MathStudio;

const talkLabel = 'Talk with the teacher';

extension on WidgetTester {
  /// Words reach the session after the frame of one pump, and show on the next.
  Future<void> hear(FakeSpeechIo io, String text, {bool last = true}) async {
    io.hear(text, last: last);
    await pump();
    await pump();
  }

  /// Ends the session and lets its last timers run out.
  Future<void> closeVoice(Harness h) async {
    h.app.study?.voice.end();
    await pump(const Duration(seconds: 5));
  }
}

extension on Harness {
  /// One utterance, and what follows from it short of the send delay.
  Future<void> say(FakeSpeechIo io, String text) async {
    await tester.hear(io, text);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 600));
    await settle();
  }
}

Future<(Harness, FakeSpeechIo)> lesson(
  WidgetTester tester, {
  int step = 1,
  FakeSpeechIo? speech,
  FakeStudio? studio,
  Size size = phone,
  bool introSeen = true,
}) async {
  final io = speech ?? FakeSpeechIo();
  final h = await pumpApp(tester, size: size, studio: studio, speech: io);
  await h.app.saveSettings(introSeen: introSeen);
  await h.study(step);
  return (h, io);
}

Future<(Harness, FakeSpeechIo)> talking(
  WidgetTester tester, {
  int step = 1,
  FakeSpeechIo? speech,
  FakeStudio? studio,
  Size size = phone,
}) async {
  final (h, io) = await lesson(
    tester,
    step: step,
    speech: speech,
    studio: studio,
    size: size,
  );
  await h.tapLabel(talkLabel);
  return (h, io);
}

String field(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(replyFieldKey)).controller!.text;

extension on Harness {
  /// A narrow window's message box is in the panel, closed until asked for.
  Future<void> openBox() async {
    app.study!.openPanel();
    await settle();
  }
}

void main() {
  testWidgets('the reply box keeps the keyboard after the first letter', (
    tester,
  ) async {
    final (h, _) = await lesson(tester);
    await h.openBox();
    final box = find.byKey(replyFieldKey);
    final editable = find.descendant(
      of: box,
      matching: find.byType(EditableText),
    );
    await tester.tap(box);
    await h.settle();
    final before = tester.state(editable);
    // Through the keyboard connection, as a device types; enterText would
    // open a new one.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'W',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await h.settle();
    expect(field(tester), 'W');
    expect(tester.state(editable), same(before));
    expect(tester.testTextInput.hasAnyClients, isTrue);
  });

  testWidgets('without speech there is no voice control', (tester) async {
    final h = await pumpApp(tester);
    await h.study(1);
    expect(find.bySemanticsLabel(talkLabel), findsNothing);
    expect(find.bySemanticsLabel('Read this line aloud'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await h.settle();
    expect(find.text('Use voice'), findsNothing);
  });

  testWidgets('with no recogniser Talk is absent and reading still works', (
    tester,
  ) async {
    final (h, io) = await lesson(
      tester,
      step: 4,
      speech: FakeSpeechIo(recognition: Recognition.none),
    );
    expect(find.bySemanticsLabel(talkLabel), findsNothing);
    await h.tapLabel('Read this line aloud');
    expect(io.spoken, isNotEmpty);
    expect(io.listens, isEmpty);
    expect(io.permissionAsked, 0);
  });

  testWidgets('the first tap explains, and Not now asks for nothing', (
    tester,
  ) async {
    final (h, io) = await lesson(tester, introSeen: false);
    expect(io.permissionAsked, 0);
    await h.tapLabel(talkLabel);
    expect(find.textContaining('may send audio to Google'), findsOneWidget);
    await h.tap('Not now');
    expect(io.permissionAsked, 0);
    expect(io.listens, isEmpty);
    expect(h.app.settings.introSeen, isFalse);

    await h.tapLabel(talkLabel);
    await h.tap('Use voice');
    expect(io.permissionAsked, 1);
    expect(h.app.settings.introSeen, isTrue);
    expect(io.spoken, isNotEmpty);
    expect(io.listening, isNotNull);
    expect(find.textContaining('Listening'), findsOneWidget);
    await h.tap('End');
    expect(io.listening, isNull);
    await tester.closeVoice(h);
  });

  testWidgets('a refused microphone says so and leaves typing', (tester) async {
    final (h, io) = await talking(
      tester,
      speech: FakeSpeechIo(permission: false),
    );
    expect(
      find.text('Microphone access is off. You can still type.'),
      findsOneWidget,
    );
    expect(io.listens, isEmpty);
    await h.openBox();
    await tester.enterText(find.byKey(replyFieldKey), 'typed anyway');
    await h.settle();
    expect(field(tester), 'typed anyway');
    await tester.closeVoice(h);
  });

  testWidgets('next by voice moves through the lesson', (tester) async {
    final (h, io) = await talking(tester);
    final study = h.app.study!;
    for (var step = 2; step <= 4; step++) {
      await h.say(io, 'next');
      expect(study.anchorStep.number, step);
      expect(io.listening, isNotNull);
    }
    await h.say(io, 'back');
    expect(study.anchorStep.number, 3);
    expect(study.thread, isEmpty);
    await tester.closeVoice(h);
  });

  testWidgets('skip checks, then the recap of what applies', (tester) async {
    final (h, io) = await talking(tester, step: 5);
    await h.say(io, 'commit');
    expect(io.spoken.last, contains('Say A, B, C or D'));
    await h.say(io, 'skip checks');
    expect(h.app.study!.anchorStep.number, 6);
    await tester.closeVoice(h);
  });

  testWidgets('b selects, only check grades, nothing is told before', (
    tester,
  ) async {
    final (h, io) = await talking(tester, step: 5);
    final study = h.app.study!;
    final quiz = study.anchorStep.quizzes.first;
    final all = io.spoken.join(' ');
    expect(all, contains('Check 1 of'));
    expect(all, contains('A: '));
    expect(all, contains('low, medium or high'));

    await h.say(io, 'bee');
    expect(study.quizState(quiz).selected, 1);
    expect(study.quizState(quiz).verdictFor(quiz), isNull);
    expect(io.spoken.last, 'Say check, or pick another.');
    await h.say(io, 'high');
    expect(study.quizState(quiz).confidence, Confidence.high);
    expect(io.spoken, isNot(contains('Correct.')));
    expect(io.spoken, isNot(contains('Not quite.')));

    final before = io.spoken.length;
    await h.say(io, 'check');
    final verdict = study.quizState(quiz).verdictFor(quiz)!;
    final why = spokenForm(verdict.explanation);
    expect(io.spoken.take(before), isNot(contains(why.first)));
    expect(io.spoken.skip(before), containsAll(why));
    expect(io.spoken[before], verdict.correct ? 'Correct.' : 'Not quite.');
    expect(io.listening, isNotNull);
    await tester.closeVoice(h);
  });

  testWidgets('other words at a check select nothing', (tester) async {
    final (h, io) = await talking(tester, step: 5);
    final study = h.app.study!;
    final quiz = study.anchorStep.quizzes.first;
    await h.say(io, 'check');
    expect(io.spoken, contains("There's no check selected yet."));
    await tester.hear(io, 'banana');
    expect(study.quizState(quiz).selected, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(study.askState.draft, 'banana');
    expect(study.thread, isEmpty);
    await tester.closeVoice(h);
  });

  testWidgets('a guess is held until commit, the key idea unsaid', (
    tester,
  ) async {
    final (h, io) = await talking(tester, step: 8);
    final study = h.app.study!;
    expect(io.spoken, contains("What's your guess?"));
    await h.say(io, 'one pass per weight');
    final segment = study.anchorStep.segmentId;
    expect(study.gate(segment).text, 'one pass per weight');
    expect(find.text('one pass per weight'), findsOneWidget);
    expect(study.anchorStep.prediction!.status, PredictionStatus.open);
    expect(io.spoken, contains("I have: 'one pass per weight'."));
    expect(io.spoken, isNot(contains('Here is the key idea.')));

    await h.say(io, 'commit');
    final prediction = study.anchorStep.prediction!;
    expect(prediction.status, PredictionStatus.committed);
    final idea = spokenForm(prediction.keyIdeaMd!);
    expect(
      io.spoken.indexOf(idea.first),
      greaterThan(io.spoken.indexOf('Here is the key idea.')),
    );
    expect(io.spoken, contains('Had it, partly, or missed it?'));
    await h.say(io, 'partly');
    expect(study.anchorStep.prediction!.selfRating, SelfRating.partly);
    await tester.closeVoice(h);
  });

  testWidgets('a message is sent once, after a second', (tester) async {
    final (h, io) = await talking(tester, step: 9);
    final study = h.app.study!;
    await h.openBox();
    await tester.enterText(find.byKey(replyFieldKey), 'half typed');
    await tester.pump();
    await tester.hear(io, 'what comes next?');
    expect(find.text('● Sending'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 900));
    expect(study.thread, isEmpty);
    await tester.pump(const Duration(milliseconds: 200));
    await h.settle();
    await tester.pump(const Duration(seconds: 2));
    await h.settle();
    expect(
      study.thread.where((m) => m.role == MessageRole.learner).single.textMd,
      'what comes next?',
    );
    expect(study.anchorStep.number, 9);
    // The typed words were not part of it, and are still there.
    expect(study.askState.draft, 'half typed');
    expect(io.listening, isNotNull);
    await tester.closeVoice(h);
  });

  testWidgets('Cancel sends nothing and keeps the words', (tester) async {
    final (h, io) = await talking(tester, step: 9);
    final study = h.app.study!;
    await tester.hear(io, 'why reverse mode');
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(seconds: 2));
    expect(study.thread, isEmpty);
    await h.openBox();
    expect(field(tester), 'why reverse mode');
    await tester.closeVoice(h);
  });

  testWidgets('speaking again takes the message back and goes on', (
    tester,
  ) async {
    final (h, io) = await talking(tester, step: 9);
    final study = h.app.study!;
    await tester.hear(io, 'why reverse mode');
    await tester.hear(io, 'needs one pass');
    await tester.pump(const Duration(milliseconds: 1100));
    await h.settle();
    expect(
      study.thread.where((m) => m.role == MessageRole.learner).single.textMd,
      'why reverse mode needs one pass',
    );
    await tester.closeVoice(h);
  });

  testWidgets('a streamed reply is spoken by sentence, once', (tester) async {
    final studio = FakeStudio()
      ..useModel()
      ..replies[TurnKind.answer] =
          'It runs backwards. That needs one pass. Then you have it.'
      ..holdTurns = true;
    final (h, io) = await talking(tester, step: 9, studio: studio);
    await h.say(io, 'why reverse mode');
    studio
      ..holdTurns = false
      ..releaseTurn();
    await h.settle();
    for (final sentence in [
      'It runs backwards.',
      'That needs one pass.',
      'Then you have it.',
    ]) {
      expect(io.spoken.where((s) => s == sentence), hasLength(1));
    }
    expect(io.spoken, isNot(anyElement(contains('tokens'))));
    expect(io.listening, isNotNull);
    await tester.closeVoice(h);
  });

  testWidgets('media pauses the session and stopping resumes it', (
    tester,
  ) async {
    final (h, io) = await talking(tester, step: 8);
    await h.say(io, 'just show me');
    final player = h.players.last;
    await player.play();
    await h.settle();
    expect(find.text('‖ Paused while the clip plays'), findsOneWidget);
    expect(io.listening, isNull);
    await player.pause();
    await h.settle();
    expect(io.listening, isNotNull);
    await h.say(io, 'pause');
    expect(io.listening, isNull);
    await h.tap('Resume');
    expect(io.listening, isNotNull);
    await tester.closeVoice(h);
  });

  testWidgets('two silent listens end it and say why', (tester) async {
    final (h, io) = await talking(tester);
    io.silence();
    await h.settle();
    expect(io.spoken.last, "I didn't hear anything.");
    io.silence();
    await tester.pump();
    await tester.pump();
    expect(find.text('Voice ended: nobody spoke.'), findsOneWidget);
    expect(io.listening, isNull);
    await tester.pump(const Duration(seconds: 4));
    await h.settle();
    expect(find.text('Voice ended: nobody spoke.'), findsNothing);
  });

  testWidgets('a tap stops the teacher and listens', (tester) async {
    final io = FakeSpeechIo()..holdSpeech = true;
    final (h, _) = await talking(tester, speech: io);
    expect(find.text('▸ Speaking'), findsOneWidget);
    expect(io.listening, isNull);
    await tester.tap(find.text('▸ Speaking'));
    await tester.pump();
    expect(io.stops, 1);
    expect(io.speaking, isFalse);
    expect(io.listening, isNotNull);
    await tester.closeVoice(h);
  });

  testWidgets('talking over the teacher interrupts; its echo does not', (
    tester,
  ) async {
    final io = FakeSpeechIo(canInterrupt: true)..holdSpeech = true;
    final (h, _) = await talking(tester, step: 9, speech: io);
    final study = h.app.study!;
    final echo = io.spoken.last;
    await tester.hear(io, echo, last: false);
    expect(io.speaking, isTrue);
    await tester.hear(io, '$echo wait why zebra', last: false);
    expect(io.speaking, isFalse);
    await tester.hear(io, '$echo wait why zebra');
    await tester.pump(const Duration(milliseconds: 1100));
    await h.settle();
    expect(
      study.thread.where((m) => m.role == MessageRole.learner).single.textMd,
      'wait why zebra',
    );
    await tester.closeVoice(h);
  });

  testWidgets('leaving the lesson releases the microphone', (tester) async {
    final (h, io) = await talking(tester);
    expect(io.listening, isNotNull);
    h.app.back();
    await h.settle();
    expect(io.listening, isNull);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('going to the background ends the session', (tester) async {
    final (h, io) = await talking(tester);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(io.listening, isNull);
    expect(h.app.study!.voice.live, isFalse);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.closeVoice(h);
  });

  testWidgets('a recogniser without a connection ends with the line', (
    tester,
  ) async {
    final (h, io) = await talking(tester);
    io.fail(SpeechProblem.needsConnection);
    await tester.pump();
    await tester.pump();
    expect(
      find.textContaining('needs a connection on this device'),
      findsOneWidget,
    );
    await tester.closeVoice(h);
  });

  testWidgets('Read aloud speaks the line on page open, without a mic', (
    tester,
  ) async {
    final io = FakeSpeechIo();
    final h = await pumpApp(tester, speech: io);
    await h.app.saveSettings(readAloud: true);
    await h.study(4);
    final line = h.app.study!.anchorStep.opening!.textMd;
    expect(io.spoken, spokenForm(line));
    expect(io.listens, isEmpty);
    expect(io.permissionAsked, 0);
  });

  testWidgets('maths is read aloud in words', (tester) async {
    final io = FakeSpeechIo();
    final h = await pumpApp(tester, studio: MathStudio(), speech: io);
    final app = h.app;
    await app.saveSettings(introSeen: true);
    await h.study(1);
    h.app.study!.voice.readLine(r'So $x^2$ grows.');
    await h.settle();
    expect(io.spoken.join(' '), contains('spoken x squared grows.'));
    expect(io.spoken.join(' '), isNot(contains(r'$')));
    await tester.closeVoice(h);
  });

  testWidgets('with a screen reader nothing is said and Talk dictates', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final io = FakeSpeechIo();
    final h = await pumpApp(tester, speech: io);
    await h.app.saveSettings(introSeen: true, readAloud: true);
    await h.study(9);
    expect(find.bySemanticsLabel('Read this line aloud'), findsNothing);
    await h.tapLabel('Dictate');
    await tester.hear(io, 'why reverse mode');
    await tester.pump(const Duration(seconds: 2));
    await h.openBox();
    expect(field(tester), 'why reverse mode');
    expect(h.app.study!.thread, isEmpty);
    expect(io.spoken, isEmpty);
    expect(io.listening, isNull);
    await tester.closeVoice(h);
  });

  testWidgets('a lost-me list is answered by ordinal', (tester) async {
    final (h, io) = await talking(tester, step: 9);
    await h.say(io, 'that lost me');
    expect(io.spoken, contains('Or say none of these.'));
    expect(io.spoken, anyElement(startsWith('One: ')));
    await h.say(io, 'first');
    expect(io.spoken, anyElement(startsWith('I matched that to ')));
    await tester.closeVoice(h);
  });

  testWidgets('on a laptop M talks and Esc stops the teacher', (tester) async {
    final io = FakeSpeechIo();
    final (h, _) = await lesson(tester, speech: io, size: laptop);
    // In the open panel's message box.
    expect(find.bySemanticsLabel(talkLabel), findsOneWidget);
    io.holdSpeech = true;
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await h.settle();
    expect(h.app.study!.voice.speaking, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.settle();
    expect(io.speaking, isFalse);
    expect(io.listening, isNotNull);
    expect(h.app.route.screen, Screen.study);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await h.settle();
    expect(h.app.study!.voice.live, isFalse);
    expect(io.listening, isNull);
    await tester.closeVoice(h);
  });
}
