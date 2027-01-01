// Correcting, erasing and Pause (R30.12, R30.U10, UX §7.10.8), and the recap's
// page sentences, with the core's answers set on FakeStudio.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/knowledge/topic_actions.dart';
import 'package:learning_studio/knowledge/topic_page.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'fake/fake_studio.dart';
import 'helpers.dart';

const _topic = 'math.jacobian';
const _sentence = 'Came back after 6 weeks: faded, not lost.';

const _question = ConceptQuestion(
  conceptId: _topic,
  quizId: 'math.jacobian.RQ1',
  promptMd: 'What do the rows stand for?',
  choices: ['Outputs', 'Inputs'],
);

/// Calls one of the actions as a screen would; the answer lands in the list.
List<bool> _call(
  Harness h,
  Future<bool> Function(BuildContext context) action,
) {
  final done = <bool>[];
  unawaited(
    action(h.tester.element(find.byType(Scaffold).first)).then(done.add),
  );
  return done;
}

Future<Harness> _app(
  WidgetTester tester,
  FakeStudio studio, {
  Size size = phone,
}) async {
  final h = await pumpApp(tester, size: size, studio: studio);
  await h.settle();
  return h;
}

/// The knowledge a lesson would show: an opening, a step line and a recap.
FakeStudio _knowing() => FakeStudio()
  ..opening = const LessonOpening(
    lines: [BeliefLine(id: LineId.o2, text: 'Softmax has caught you before.')],
  )
  ..stepPlans['L01.S09'] = const StepPlan(
    line: BeliefLine(id: LineId.w1, text: 'This one has gone wrong lately.'),
    checkFirst: false,
    oneMoreCheck: _question,
  )
  ..recapPlan = const BeliefLine(id: LineId.nPlan, text: 'Come back when?')
  ..recapAdded = const [
    RecapSentence(
      topicId: _topic,
      topicName: 'Jacobian matrix',
      section: "What I've seen",
      text: _sentence,
    ),
  ];

Future<Uint8List> _pixels(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byType(RepaintBoundary).first,
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!.buffer.asUint8List();
  }))!;
}

void main() {
  for (final (name, size) in const [('phone', phone), ('laptop', laptop)]) {
    testWidgets('start fresh on a topic, $name', (tester) async {
      final studio = FakeStudio();
      final h = await _app(tester, studio, size: size);
      final done = _call(
        h,
        (c) => thatsNotRight(c, seriesId: 's', topicId: _topic, title: 'J'),
      );
      await h.settle();
      // No check in the course: only the second choice does anything.
      expect(find.text('This course has no check on it.'), findsOneWidget);
      await h.tap('Start fresh on this');
      expect(done, [true]);
      expect(studio.knowledgeCalls, ['startFreshOn $_topic']);
    });

    testWidgets('check me now, $name', (tester) async {
      final studio = FakeStudio()..topicQuestions = [_question];
      final h = await _app(tester, studio, size: size);
      final done = _call(
        h,
        (c) => thatsNotRight(c, seriesId: 's', topicId: _topic, title: 'J'),
      );
      await h.settle();
      await h.tap('Check me now');
      await h.tapLabel(RegExp('^A, Outputs'));
      await h.tap('Check');
      await h.tap('Done');
      expect(done, [true]);
      expect(studio.knowledgeCalls, [
        'answerConceptCheck ${_question.quizId} 0',
      ]);
    });

    testWidgets('remove waits for Undo to pass, $name', (tester) async {
      final studio = FakeStudio();
      final h = await _app(tester, studio, size: size);
      Future<bool> remove(BuildContext c) => removeSentence(
        c,
        seriesId: 's',
        topicId: _topic,
        section: 'S',
        text: _sentence,
      );

      final undone = _call(h, remove);
      await h.settle();
      await h.tap('Undo');
      expect(undone, [false]);
      await tester.pump(const Duration(seconds: 6));
      expect(studio.knowledgeCalls, isEmpty);

      final removed = _call(h, remove);
      await tester.pump(const Duration(seconds: 4));
      expect(studio.knowledgeCalls, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      await h.settle();
      expect(removed, [true]);
      expect(studio.knowledgeCalls, ['removePageSentence $_topic $_sentence']);
    });

    testWidgets('delete and erase say what goes, $name', (tester) async {
      final studio = FakeStudio();
      final h = await _app(tester, studio, size: size);
      var done = _call(h, (c) => deletePage(c, topicId: _topic, title: 'J'));
      await h.settle();
      expect(
        find.textContaining('To remove those too, use Erase'),
        findsOneWidget,
      );
      await h.tap('Cancel');
      expect(done, [false]);
      expect(studio.knowledgeCalls, isEmpty);

      done = _call(h, (c) => eraseTopic(c, topicId: _topic, title: 'J'));
      await h.settle();
      expect(
        find.textContaining('older versions there still hold'),
        findsOneWidget,
      );
      await h.tap('Erase');
      expect(done, [true]);
      expect(studio.knowledgeCalls, ['eraseTopic $_topic']);
      expect(find.text('Erased J.'), findsOneWidget);
    });

    testWidgets('erasing re-reads the open conversation, $name', (
      tester,
    ) async {
      ThreadMessage said(String id, MessageRole role, String text) =>
          ThreadMessage(
            msgId: id,
            at: '2027-01-01T10:00:00Z',
            pageId: 'L01.S09',
            role: role,
            source: MessageSource.course,
            textMd: text,
            stopped: false,
            cards: const [],
            suggestions: const [],
          );
      final studio = FakeStudio();
      final belief = said('m1', MessageRole.teacher, 'You have gone wrong.');
      final h = await _app(tester, studio, size: size);
      await h.study(9);
      studio.threads['L01.S09'] = [
        belief,
        said('m2', MessageRole.learner, 'Why?'),
      ];
      await h.app.study!.reloadThread();
      expect(h.app.study!.thread.map((m) => m.msgId), ['m1', 'm2']);
      studio.onErase = () => studio.threads['L01.S09']!.remove(belief);

      final done = _call(h, (c) => eraseTopic(c, topicId: _topic, title: 'J'));
      await h.settle();
      expect(
        find.textContaining('in your lesson conversations all go'),
        findsOneWidget,
      );
      await h.tap('Erase');
      expect(done, [true]);
      expect(h.app.study!.thread.map((m) => m.msgId), ['m2']);
    });

    testWidgets('erase everything asks for more than a tap, $name', (
      tester,
    ) async {
      final studio = FakeStudio();
      final h = await _app(tester, studio, size: size);
      final done = _call(h, eraseEverything);
      await h.settle();
      expect(find.textContaining('Your place in each course'), findsOneWidget);
      expect(
        find.textContaining('older versions there still hold'),
        findsOneWidget,
      );
      if (size == laptop) {
        await h.tap('Erase everything');
        expect(studio.knowledgeCalls, isEmpty);
        await tester.enterText(find.byType(TextField), 'ERASE');
        await h.settle();
        await h.tap('Erase everything');
      } else {
        await h.tap('Hold to erase everything');
        expect(studio.knowledgeCalls, isEmpty);
        final hold = await tester.startGesture(
          tester.getCenter(find.text('Hold to erase everything')),
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(seconds: 2));
        await hold.up();
        await h.settle();
      }
      expect(done, [true]);
      expect(studio.knowledgeCalls, ['eraseKnowledge']);
    });

    testWidgets('the recap shows what was added, $name', (tester) async {
      final studio = _knowing();
      final h = await _app(tester, studio, size: size);
      await h.study(studio.segments.length);
      final page = find.byKey(const ValueKey('lesson'));
      Finder onPage(String text) => find.descendant(
        of: page,
        matching: find.textContaining(text, findRichText: true),
      );
      expect(onPage('Added to your page on Jacobian matrix'), findsOneWidget);

      Future<void> press(String label) async {
        await Scrollable.ensureVisible(
          tester.element(find.text(label).first),
          alignment: 0.5,
        );
        await h.settle();
        await h.tap(label);
      }

      studio.topicPages[_topic] = _page('---\n---\n- $_sentence [^1]\n');
      await press('Edit');
      await tester.enterText(find.byType(TextField).last, 'I forgot it.');
      await h.tap('Done');
      expect(
        studio.knowledgeCalls.last,
        'saveTopicPage $_topic ---\n---\n- I forgot it. [^1]\n',
      );

      await press('Open topic');
      expect(find.byType(TopicView), findsOneWidget);
      await tester.binding.handlePopRoute();
      await h.settle();

      await press('Remove');
      expect(onPage(_sentence), findsNothing);
      studio.recapAdded = [];
      await tester.pump(const Duration(seconds: 6));
      await h.settle();
      expect(
        studio.knowledgeCalls.last,
        'removePageSentence $_topic $_sentence',
      );
    });

    // PLAN 9d acceptance 6. The previous build had no knowledge, which is a
    // core that says nothing.
    testWidgets('with Pause on a lesson is the same for everyone, $name', (
      tester,
    ) async {
      Future<List<Uint8List>> screens(FakeStudio studio) async {
        await tester.pumpWidget(const SizedBox.shrink());
        // Tall, so that the whole page is in the picture.
        final tall = Size(size.width, 3000);
        final h = await _app(tester, studio, size: tall);
        final shots = <Uint8List>[];
        for (final step in [9, studio.segments.length]) {
          await h.study(step);
          await tester.pump(const Duration(seconds: 10));
          await h.settle();
          shots.add(await _pixels(tester));
        }
        return shots;
      }

      final plain = await screens(FakeStudio());
      final paused = await screens(_knowing()..isPaused = true);
      final knowing = await screens(_knowing());
      for (final (i, shot) in plain.indexed) {
        expect(paused[i], orderedEquals(shot), reason: 'screen $i');
        expect(knowing[i], isNot(orderedEquals(shot)), reason: 'screen $i');
      }
    });

    testWidgets('Pause in Settings, and an open lesson goes quiet, $name', (
      tester,
    ) async {
      final studio = _knowing();
      final h = await _app(tester, studio, size: size);
      await h.study(9);
      expect(find.text('One more check'), findsOneWidget);
      final done = _call(h, (c) async => setTeacherPaused(c, true));
      await h.settle();
      expect(done, [true]);
      expect(find.text('One more check'), findsNothing);
      h.app.go(Screen.settings);
      await h.settle();
      await Scrollable.ensureVisible(
        tester.element(find.text('Pause')),
        alignment: 0.5,
      );
      await h.settle();
      expect(find.textContaining('Your progress and reviews'), findsOneWidget);
      await h.tap('Pause');
      expect(studio.isPaused, isFalse);
    });
  }
}

TopicPage _page(String text) => TopicPage(
  topicId: _topic,
  title: 'Jacobian matrix',
  areaTitle: '',
  courses: const [],
  labels: const [],
  stateWords: '',
  mixUp: false,
  whySummary: '',
  why: const [],
  blocks: const [],
  myNotes: const [],
  text: text,
);
