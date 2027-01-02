// R30.14 and UX §7.10.7, §7.10.9 in the lesson: the question before a server's
// first turn, the tag on a reply that read pages, Your topics in the panel's
// menu, and what may be said aloud.
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/knowledge/topics_screen.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'fake/fake_speech_io.dart';
import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'lesson_helpers.dart';

const _yes = "Yes, for this lesson's pages and notes";
const _typed = 'Why rows and not columns?';

FakeStudio _cloud() => FakeStudio()
  ..useModel(
    kind: ProviderKind.claude,
    model: 'claude-opus-5-6',
    url: 'https://api.anthropic.com',
  )
  ..sharing = const TeacherSharing(
    provider: ProviderKind.claude,
    host: HostClass.internet,
    needsChoice: true,
    choice: ShareChoice.notAsked,
  );

Future<void> _ask(Harness h) async {
  h.app.study!.openAsk();
  await h.settle();
  await h.reply(_typed);
}

Future<(Harness, FakeSpeechIo)> _talking(
  WidgetTester tester,
  FakeStudio studio, {
  int step = 9,
}) async {
  final io = FakeSpeechIo();
  final h = await pumpApp(tester, studio: studio, speech: io);
  await h.app.saveSettings(introSeen: true);
  await h.study(step);
  await h.tapLabel('Talk with the teacher');
  return (h, io);
}

Future<void> _say(Harness h, FakeSpeechIo io, String text) async {
  io.hear(text);
  await h.tester.pump();
  await h.tester.pump();
  await h.tester.pump(const Duration(milliseconds: 1200));
  await h.settle();
}

Future<void> _close(Harness h) async {
  h.app.study?.voice.end();
  await h.tester.pump(const Duration(seconds: 5));
}

void main() {
  for (final (name, size) in const [('phone', phone), ('laptop', laptop)]) {
    for (final (label, choice) in const [(_yes, true), ('No', false)]) {
      testWidgets('asked before the turn, which then goes: $label, $name', (
        tester,
      ) async {
        final studio = _cloud();
        final h = await pumpApp(tester, size: size, studio: studio);
        await h.arrive(Screen.course, 2);
        await _ask(h);
        // The question is saved and on screen; nothing has been sent.
        expect(studio.turnRequests, isEmpty);
        expect(find.text(_typed), findsWidgets);
        await h.tap(label);
        expect(studio.knowledgeCalls, contains('setTeacherSharing $choice'));
        expect(studio.turnRequests.single.kind, TurnKind.answer);
      });
    }

    testWidgets('dismissed, the turn still goes, $name', (tester) async {
      final studio = _cloud();
      final h = await pumpApp(tester, size: size, studio: studio);
      await h.arrive(Screen.course, 2);
      await _ask(h);
      await tester.tapAt(const Offset(4, 4));
      await h.settle();
      expect(studio.turnRequests.single.kind, TurnKind.answer);
      expect(find.text(_typed), findsWidgets);
    });

    testWidgets('a reply that read pages says so and opens it, $name', (
      tester,
    ) async {
      final studio = FakeStudio()
        ..useModel()
        ..readPages = true;
      final h = await pumpApp(tester, size: size, studio: studio);
      await h.arrive(Screen.course, 2);
      await _ask(h);
      final tag = find.textContaining(
        'read your pages for this lesson',
        findRichText: true,
      );
      expect(tag, findsWidgets);
      await tester.ensureVisible(tag.last);
      await h.settle();
      await tester.tap(tag.last);
      await h.settle();
      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('Your topics is in the panel menu, $name', (tester) async {
      final h = await pumpApp(tester, size: size);
      await h.arrive(Screen.course, 2);
      h.app.study!.openAsk();
      await h.settle();
      await tester.tap(find.bySemanticsLabel('Conversation menu'));
      await h.settle();
      await h.tap('Your topics');
      expect(find.byType(TopicsScreen), findsOneWidget);
    });
  }

  const fluency = LessonOpening(
    lines: [],
    fluency: BeliefLine(
      id: LineId.f1,
      text: 'Where are you with it?',
      areaId: 'math',
    ),
  );

  for (final (said, call) in const [
    ("I've met it", 'declareFluency math met'),
    ('I could teach it', 'declareFluency math teaches'),
    ('skip', 'skipFluency math'),
  ]) {
    testWidgets('the fluency question takes "$said"', (tester) async {
      final studio = FakeStudio()..opening = fluency;
      final (h, io) = await _talking(tester, studio);
      await _say(h, io, said);
      expect(studio.knowledgeCalls, [call]);
      expect(find.text('Where are you with it?'), findsNothing);
      await _close(h);
    });
  }

  for (final (said, reply) in const [
    ('the rows are outputs', NudgeReply.taken),
    ('just show me', NudgeReply.declined),
  ]) {
    testWidgets('"what makes you sure?" takes "$said"', (tester) async {
      final studio = FakeStudio()
        ..certaintyCheck = const BeliefLine(
          id: LineId.c1,
          text: 'Before I show you: what makes you sure?',
        );
      final (h, io) = await _talking(tester, studio, step: 10);
      await _say(h, io, 'a');
      await _say(h, io, 'check');
      final quiz = h.app.study!.anchorStep.quizzes.first;
      expect(h.app.study!.quizState(quiz).certainty, isNotNull);
      await _say(h, io, said);
      expect(h.app.study!.quizState(quiz).certainty, isNull);
      expect(h.app.study!.quizState(quiz).verdictFor(quiz), isNotNull);
      expect(
        studio.knowledgeCalls,
        contains('answerNudge checkCertainty ${reply.name}'),
      );
      // The reason is an answer, not a message.
      expect(studio.calls.where((c) => c.startsWith('ask')), isEmpty);
      await _close(h);
    });
  }

  for (final (said, done) in const [('later', true), ('do it now', false)]) {
    testWidgets('a refresher offer takes "$said"', (tester) async {
      final studio = FakeStudio()
        ..opening = const LessonOpening(
          lines: [BeliefLine(id: LineId.o1, text: 'Three minutes first?')],
          refresher: RefresherCard(
            refresherId: 'R-1',
            topicId: 'math.jacobian',
            title: 'Jacobian matrix',
            minutes: 3,
            note: '',
            group: RefresherGroup.beforeNext,
          ),
        );
      final (h, io) = await _talking(tester, studio);
      await _say(h, io, said);
      if (done) {
        expect(studio.knowledgeCalls, ['respondRefresher R-1 later']);
        expect(find.text('Do it now'), findsNothing);
      } else {
        // The run opens over the lesson.
        expect(find.textContaining('This refresher'), findsOneWidget);
      }
      await _close(h);
    });
  }
}
