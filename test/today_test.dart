import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/widgets/recap_facts.dart';
import 'package:learning_studio/widgets/spine.dart';
import 'package:learning_studio/widgets/teacher_line.dart';
import 'package:material_ui/material_ui.dart';

import 'a11y_test.dart' show check;
import 'fake/fake_studio.dart';
import 'helpers.dart';

const widths = [320.0, 360.0, 599.0, 600.0, 820.0, 1023.0, 1024.0, 1440.0];
const destinations = ['Today', 'Course', 'Review', 'Concepts'];

Finder containing(String text) => find.textContaining(text, findRichText: true);

/// The one filled button: the move on.
Finder filled(String label) => find.byWidgetPredicate(
  (w) =>
      w is Container &&
      w.decoration == null &&
      w.child is Row &&
      (w.child! as Row).children.any(
        (c) =>
            c is Flexible && c.child is Text && (c.child as Text).data == label,
      ),
);

Finder item(String label) => find.bySemanticsLabel(RegExp('^$label(,|\$)'));

Future<Harness> open(
  WidgetTester tester,
  TodayStage stage, {
  Size size = phone,
  double textScale = 1,
  FakeStudio? studio,
}) => pumpApp(
  tester,
  size: size,
  textScale: textScale,
  studio: (studio ?? FakeStudio())..todayAt(stage),
);

Future<void> openGap(FakeStudio studio) => studio.ask(
  request: const AskRequest(
    seriesId: seriesId,
    lectureId: 'L01',
    segmentId: 'L01.S09',
    questionText: 'what is a jacobian?',
    requestId: 'r1',
  ),
);

class _LocalModel extends FakeStudio {
  _LocalModel() {
    appSettings = const AppSettings(
      theme: ThemeChoice.system,
      readingSize: 2,
      pace: Pace.withTeacher,
      providers: [
        ProviderProfile(
          kind: ProviderKind.local,
          baseUrl: 'http://localhost:11434/v1',
          model: 'llama3.2',
        ),
      ],
      activeProvider: ProviderKind.local,
      replyLimit: 40,
    );
  }

  @override
  HostClass hostClass({required String baseUrl}) => HostClass.thisDevice;
}

void main() {
  group('Today', () {
    testWidgets('first run: lands here, introduces, starts L01', (
      tester,
    ) async {
      final h = await open(tester, TodayStage.firstRun);
      expect(h.app.route.screen, Screen.today);
      expect(containing('This course is 24 lessons'), findsOneWidget);
      expect(find.text('from the course'), findsOneWidget);
      expect(find.text('27 steps · 2:00'), findsOneWidget);
      expect(filled('Start L01'), findsOneWidget);
      expect(containing('Review first'), findsNothing);
      expect(find.text('Teacher: from the course only.'), findsOneWidget);
      await h.tap('Start L01');
      expect(h.app.route.screen, Screen.study);
      expect(h.app.study!.lectureId, 'L01');
    });

    testWidgets('mid-lesson: where you are and what is waiting', (
      tester,
    ) async {
      final studio = FakeStudio()..dueQuizIds = ['L01.Q01', 'L01.Q02'];
      await openGap(studio);
      final h = await open(tester, TodayStage.midLesson, studio: studio);
      expect(
        containing('Welcome back. You stopped at step 9 of 27 in L01'),
        findsOneWidget,
      );
      expect(containing('Two things are waiting'), findsOneWidget);
      // What is done, not where the learner stands.
      expect(find.text('8 of 27 done'), findsOneWidget);
      expect(find.text('+6 min review'), findsOneWidget);
      expect(tester.widget<Spine>(find.byType(Spine)).current, 8);
      expect(filled('Continue L01'), findsOneWidget);
      expect(find.text('Review first · 2 min'), findsOneWidget);
      expect(
        find.text('Do the Jacobian matrix review · 9 min'),
        findsOneWidget,
      );
      await h.tap('Continue L01');
      expect(h.app.study!.anchorStep.number, 9);
      h.app.back();
      await h.settle();
      expect(h.app.route.screen, Screen.today);

      await h.tap('Review first · 2 min');
      expect(h.app.route.screen, Screen.session);
      h.app.back();
      await h.settle();

      await h.tap('Do the Jacobian matrix review · 9 min');
      expect(find.text('Review added for you · 6 min'), findsOneWidget);
    });

    testWidgets('the spine block opens the lesson at the cursor', (
      tester,
    ) async {
      final h = await open(tester, TodayStage.midLesson);
      await h.tapLabel(RegExp(r'^L01 · .*step 9 of 27.*Opens the lesson\.$'));
      expect(h.app.study!.anchorStep.number, 9);
    });

    testWidgets('between lessons: the next one', (tester) async {
      final h = await open(tester, TodayStage.betweenLessons);
      expect(containing('You finished L01. Next is L02'), findsOneWidget);
      expect(filled('Start L02'), findsOneWidget);
      expect(containing('L02 · '), findsOneWidget);
      expect(h.app.overview!.lecturesCompleted, 1);
    });

    testWidgets('course complete: says so and offers Review', (tester) async {
      final h = await open(tester, TodayStage.complete);
      expect(containing('You have finished the course.'), findsOneWidget);
      expect(find.byType(Spine), findsNothing);
      await h.tap('Review');
      expect(h.app.route.screen, anyOf(Screen.review, Screen.session));
    });

    testWidgets('it reads again on the way back', (tester) async {
      final h = await open(tester, TodayStage.firstRun);
      h.studio.todayAt(TodayStage.midLesson);
      h.app.go(Screen.course);
      await h.settle();
      h.app.go(Screen.today);
      await h.settle();
      expect(find.text('Continue L01'), findsOneWidget);
    });

    testWidgets('an error keeps the ways out and can be retried', (
      tester,
    ) async {
      final studio = FakeStudio()..todayFails = true;
      final h = await open(tester, TodayStage.firstRun, studio: studio);
      expect(containing('Today could not be loaded.'), findsOneWidget);
      expect(find.bySemanticsLabel('Settings'), findsOneWidget);
      studio.todayFails = false;
      await h.tap('Try again');
      expect(find.text('Start L01'), findsOneWidget);
    });

    testWidgets('loading shows skeleton rules, not a spinner', (tester) async {
      final h = await pumpApp(tester, studio: FakeStudio(installed: false));
      expect(h.app.route.screen, Screen.library);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('no course installed: Library alone, no navigation', (
      tester,
    ) async {
      for (final size in sizes) {
        final h = await pumpApp(
          tester,
          size: size,
          studio: FakeStudio(installed: false),
        );
        expect(h.app.route.screen, Screen.library);
        for (final label in destinations) {
          expect(find.text(label), findsNothing);
        }
        h.app.go(Screen.today);
        await h.settle();
        expect(h.app.route.screen, Screen.library);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('names the model and where it runs', (tester) async {
      await open(tester, TodayStage.firstRun, studio: _LocalModel());
      expect(find.text('Teacher: llama3.2 · on this device'), findsOneWidget);
      expect(find.text('Change'), findsOneWidget);
    });

    for (final size in [phone, laptop]) {
      testWidgets('Set up a model opens that section at ${size.width}', (
        tester,
      ) async {
        final h = await open(tester, TodayStage.firstRun, size: size);
        await h.tap('Set up a model');
        expect(h.app.route.screen, Screen.settings);
        expect(find.text('From the course only').hitTestable(), findsOneWidget);
      });
    }

    testWidgets('compact: course title opens Library, gear Settings', (
      tester,
    ) async {
      final h = await open(tester, TodayStage.firstRun);
      await h.tapLabel(RegExp('Opens library'));
      expect(h.app.route.screen, Screen.library);
      h.app.back();
      await h.settle();
      await h.tapLabel('Settings');
      expect(h.app.route.screen, Screen.settings);
    });

    testWidgets('the greeting is one turn, announced with its source', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await open(tester, TodayStage.midLesson);
      // One turn: the teacher's node holds the words and then their source.
      final turn = find.bySemanticsLabel('Teacher');
      expect(turn, findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TeacherVoice),
          matching: containing('Welcome back.'),
        ),
        findsOneWidget,
      );
      expect(find.text('from the course'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('keyboard reaches the replies in order', (tester) async {
      final studio = FakeStudio()..dueQuizIds = ['L01.Q01'];
      final h = await open(
        tester,
        TodayStage.midLesson,
        size: laptop,
        studio: studio,
      );
      final order = <String>[];
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await h.settle();
        final text = find.descendant(
          of: find.byElementPredicate(
            (e) => e == FocusManager.instance.primaryFocus?.context,
          ),
          matching: find.byType(Text),
        );
        if (text.evaluate().isNotEmpty) {
          order.add(tester.widget<Text>(text.first).data ?? '');
        }
      }
      expect(
        order.indexOf('Continue L01'),
        lessThan(order.indexOf('Review first · 1 min')),
      );
      expect(order, contains('Continue L01'));
    });

    for (final width in widths) {
      testWidgets('every stage fits at width $width, also at 200% text', (
        tester,
      ) async {
        for (final scale in [1.0, 2.0]) {
          for (final stage in TodayStage.values) {
            final studio = FakeStudio()
              ..dueQuizIds = ['L01.Q01']
              ..remedialNote = true;
            await openGap(studio);
            final h = await open(
              tester,
              stage,
              size: Size(width, 760),
              textScale: scale,
              studio: studio,
            );
            await h.app.saveSettings(readingSize: 4);
            await h.settle();
            expect(tester.takeException(), isNull, reason: '$stage $scale');
            await tester.drag(
              find.byType(Scrollable).last,
              const Offset(0, -3000),
            );
            await h.settle();
            expect(
              find.text('Set up a model').hitTestable(),
              findsOneWidget,
              reason: '$stage $scale',
            );
            await tester.pumpWidget(const SizedBox());
          }
        }
      });
    }

    for (final theme in [ThemeChoice.light, ThemeChoice.dark]) {
      testWidgets('targets, labels and contrast in ${theme.name}', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        for (final stage in TodayStage.values) {
          final studio = FakeStudio()..dueQuizIds = ['L01.Q01'];
          await openGap(studio);
          final h = await open(tester, stage, textScale: 2, studio: studio);
          await h.app.saveSettings(theme: theme);
          await check(h, '$stage');
          await tester.pumpWidget(const SizedBox());
        }
        semantics.dispose();
      });
    }
  });

  group('navigation', () {
    for (final width in widths) {
      testWidgets('four destinations at $width, Today first', (tester) async {
        final semantics = tester.ensureSemantics();
        final h = await open(
          tester,
          TodayStage.midLesson,
          size: Size(width, 760),
        );
        expect(h.app.route.screen, Screen.today);
        var last = const Offset(-1, -1);
        for (final label in destinations) {
          final at = tester.getCenter(item(label));
          // A bottom bar below 600, a leading rail from there on.
          if (width < 600) {
            expect(at.dy, greaterThan(760 - 80));
            expect(at.dx, greaterThan(last.dx));
          } else {
            expect(at.dx, lessThan(80));
            expect(at.dy, greaterThan(last.dy));
          }
          expect(tester.getSize(item(label)).height, greaterThanOrEqualTo(48));
          last = at;
        }
        expect(item('Library'), width < 600 ? findsNothing : findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('Resume')), findsNothing);
        for (final (label, screen) in [
          ('Course', Screen.course),
          ('Review', Screen.review),
          ('Concepts', Screen.concepts),
          ('Today', Screen.today),
        ]) {
          await tester.tap(item(label));
          await h.settle();
          expect(h.app.route.screen, screen);
          expect(h.app.destination, screen);
        }
        semantics.dispose();
      });
    }

    testWidgets('a short window has the rail, hidden inside a lesson', (
      tester,
    ) async {
      final h = await open(
        tester,
        TodayStage.midLesson,
        size: const Size(520, 360),
      );
      expect(find.bySemanticsLabel(RegExp('^Concepts')), findsOneWidget);
      await h.tap('Continue L01');
      expect(find.bySemanticsLabel(RegExp('^Concepts')), findsNothing);
    });

    testWidgets('Ctrl+1 to 4 go to the destinations', (tester) async {
      final h = await open(tester, TodayStage.firstRun, size: laptop);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      for (final (key, screen) in [
        (LogicalKeyboardKey.digit2, Screen.course),
        (LogicalKeyboardKey.digit3, Screen.review),
        (LogicalKeyboardKey.digit4, Screen.concepts),
        (LogicalKeyboardKey.digit1, Screen.today),
      ]) {
        await tester.sendKeyEvent(key);
        await h.settle();
        expect(h.app.route.screen, screen);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });

    testWidgets('a lesson entered from Course is left for Today', (
      tester,
    ) async {
      final h = await open(tester, TodayStage.midLesson);
      await h.tap('Course');
      await h.tap('Continue');
      expect(h.app.route.screen, Screen.study);
      await h.tapLabel('Back');
      expect(h.app.route.screen, Screen.today);
    });
  });

  group('recap facts', () {
    testWidgets('facts, body, then Next time', (tester) async {
      final semantics = tester.ensureSemantics();
      final studio = FakeStudio()..todayAt(TodayStage.midLesson);
      final facts = await studio.recapFacts(
        seriesId: seriesId,
        lectureId: 'L01',
      );
      for (final width in [320.0, 1440.0]) {
        final h = await pumpApp(tester, size: Size(width, 760), textScale: 2);
        h.app.navigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: SingleChildScrollView(
                child: RecapFactsBlock(
                  facts: facts,
                  body: const Text('The authored recap'),
                ),
              ),
            ),
          ),
        );
        await h.settle();
        expect(find.bySemanticsLabel('Teacher'), findsOneWidget);
        expect(containing('You worked through 8 of 27 steps'), findsOneWidget);
        final body = tester.getTopLeft(find.text('The authored recap')).dy;
        expect(
          tester.getTopLeft(find.text('from the course')).dy,
          lessThan(body),
        );
        expect(tester.getTopLeft(find.text('Next time')).dy, greaterThan(body));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
      semantics.dispose();
    });
  });
}
