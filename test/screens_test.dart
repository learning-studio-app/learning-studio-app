import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';

Finder containing(String text) => find.textContaining(text, findRichText: true);

void main() {
  group('library', () {
    testWidgets('get course: progress, then the course opens', (tester) async {
      final studio = FakeStudio(installed: false)..holdDownloads = true;
      final h = await pumpApp(tester, studio: studio);
      expect(find.text('Course'), findsNothing);
      expect(find.text('In development'), findsWidgets);
      await h.tap('Get course · 2.4 MB');
      expect(find.text('Downloading 13 of 27'), findsOneWidget);
      await h.tap('Cancel');
      expect(find.text('Get course · 2.4 MB'), findsOneWidget);
      studio.holdDownloads = false;
      await h.tap('Get course · 2.4 MB');
      expect(h.app.route.screen, Screen.course);
      expect(find.text('Start L01'), findsOneWidget);
    });

    for (final (kind, message) in [
      (ErrorKind.offline, "You're offline. Connect to download this course."),
      (ErrorKind.server, 'The download did not finish. Nothing was installed.'),
      (
        ErrorKind.integrity,
        'The download did not finish. Nothing was installed.',
      ),
      (
        ErrorKind.needsNewerApp,
        'This course needs a newer version of the app.',
      ),
    ]) {
      testWidgets('install failure: ${kind.name}', (tester) async {
        final studio = FakeStudio(installed: false)..installFails = kind;
        final h = await pumpApp(tester, studio: studio);
        await h.tap('Get course · 2.4 MB');
        expect(find.text(message), findsOneWidget);
        expect(find.text('Try again'), findsOneWidget);
      });
    }
  });

  testWidgets('course shows progress that matches the core', (tester) async {
    for (final size in sizes) {
      final studio = FakeStudio()..completedLectures.add('L01');
      final h = await pumpApp(tester, size: size, studio: studio);
      expect(find.text('1 of 24 lectures · 2 h of 48 h'), findsOneWidget);
      expect(containing('Phase 1 ·'), findsOneWidget);
      expect(containing('Transformer forward pass'), findsWidgets);
      await h.tapLabel(RegExp('^Lecture 1,'));
      expect(find.text('Review again'), findsOneWidget);
      expect(find.text('Objectives'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('lecture detail: offline download', (tester) async {
    final h = await pumpApp(tester, size: laptop);
    await h.tapLabel(RegExp('^Lecture 1,'));
    await tester.ensureVisible(find.text('Download'));
    await h.tap('Download');
    expect(find.text('Downloaded ✓'), findsOneWidget);
  });

  group('review', () {
    testWidgets('nothing yet', (tester) async {
      final h = await pumpApp(tester);
      await h.tap('Review');
      expect(
        find.text(
          'Nothing to review yet. Checks you answer and questions you ask '
          'will show up here.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('nothing due', (tester) async {
      final h = await pumpApp(tester);
      h.studio.verdicts['L01.Q01'] = const QuizVerdict(
        correct: true,
        answerIndex: 2,
        correctIndex: 2,
        explanation: '',
        highConfidenceMiss: false,
      );
      await h.tap('Review');
      expect(
        find.text('Nothing due. Next: tomorrow, 3 questions.'),
        findsOneWidget,
      );
    });

    testWidgets('a three-card session; the count drops per answer', (
      tester,
    ) async {
      final h = await pumpApp(tester);
      h.studio.dueQuizIds = ['L01.Q01', 'L01.Q02', 'L01.Q03'];
      await h.app.refresh();
      await h.tap('Review');
      expect(find.text('Due now (3)'), findsOneWidget);
      await h.tap('Start review');
      for (var i = 1; i <= 3; i++) {
        expect(find.text('$i of 3'), findsOneWidget);
        // Un-cued: no concept or lecture before answering.
        expect(find.textContaining('Next review'), findsNothing);
        expect(find.textContaining('L01'), findsNothing);
        await h.tap('A');
        await h.tap('Check');
        expect(h.app.overview!.reviewBadge, 3 - i);
        expect(containing('Next review:'), findsOneWidget);
        await h.tap('Next');
      }
      expect(containing('3 reviewed ·'), findsOneWidget);
      await h.tap('Done');
      expect(find.text('Due now (0)'), findsOneWidget);
    });

    testWidgets('a suggested review: why, start, not needed', (tester) async {
      final h = await pumpApp(tester);
      await h.study(9);
      h.app.study!.openAsk('what is a jacobian');
      await h.settle();
      await h.tap('Ask');
      h.app.go(Screen.review);
      await h.settle();
      expect(find.text('Suggested reviews (1)'), findsOneWidget);
      await h.tap('Why suggested?');
      expect(
        containing(
          'asked what it is · reviewed in this lecture · gap. '
          'Score: 1 × 1.0 × (1 − 0.30) = 0.70.',
        ),
        findsOneWidget,
      );
      await h.tap('Start');
      expect(find.text('Review added for you · 6 min'), findsOneWidget);
      h.app.go(Screen.review);
      await h.settle();
      await h.tap('Not needed');
      await h.tap('Remove');
      expect(find.text('Suggested reviews (1)'), findsNothing);
    });
  });

  testWidgets('concepts: search, detail, walk the diagram and back', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.tap('Concepts');
    await tester.enterText(find.byType(TextField), 'vjp');
    await h.settle();
    await h.tapLabel(RegExp('^Reverse mode: VJP'));
    expect(h.app.route.id, 'autodiff.vjp_reverse_mode');
    await h.tapLabel(RegExp('^Jacobian matrix, '));
    expect(h.app.route.id, 'math.jacobian');
    expect(find.text('No observations yet'), findsOneWidget);
    await h.tapLabel('Back');
    expect(h.app.route.id, 'autodiff.vjp_reverse_mode');
    await h.tapLabel('Back');
    await tester.enterText(find.byType(TextField), 'zzz');
    await h.settle();
    expect(find.text('No concept matches "zzz"'), findsOneWidget);
  });

  testWidgets('settings: key, test, remove', (tester) async {
    final h = await pumpApp(tester, size: tablet);
    h.app.push(Screen.settings);
    await h.settle();
    await h.tap('AI tutor');
    await tester.enterText(find.byType(TextField), 'sk-ant-bad-1234');
    await h.settle();
    await h.tap('Save key');
    expect(find.text('Key saved, ending 1234'), findsOneWidget);
    expect(h.secrets.key, 'sk-ant-bad-1234');
    await h.tap('Test key');
    expect(
      find.text('Claude rejected the key. Check it in Settings.'),
      findsOneWidget,
    );
    await h.tap('Remove key');
    expect(h.secrets.key, isNull);
  });

  testWidgets('R17: the tutor answers after the local result', (tester) async {
    final h = await pumpApp(tester, size: laptop);
    await h.app.setApiKey('sk-ant-1');
    await h.study(9);
    await h.tap('Ask about this');
    expect(containing('then sent to Claude'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'what is a jacobian');
    await h.settle();
    await h.tap('Ask');
    expect(containing('one partial derivative per output'), findsOneWidget);
    expect(find.text('Reviewed, no change'), findsOneWidget);
    await h.tap('Ask another');
    h.studio.tutorFails = ErrorKind.rateLimited;
    await tester.enterText(find.byType(TextField), 'why does vjp give a row');
    await h.settle();
    await h.tap('Ask');
    expect(find.text('The tutor is rate-limited right now.'), findsOneWidget);
    expect(containing('is what this step teaches.'), findsOneWidget);
  });

  testWidgets('settings: export, import, reset needs the title', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    h.app.push(Screen.settings);
    await h.settle();
    await h.tap('Export my data');
    await h.tap('Import data');
    await h.tap('Import');
    expect(h.studio.calls, contains('export /tmp/export.zip'));
    expect(h.studio.calls, contains('import /tmp/export.zip'));
    await h.tap('Reset progress');
    final confirm = find.descendant(
      of: find.byType(Dialog),
      matching: find.text('Reset progress'),
    );
    await tester.tap(confirm);
    await h.settle();
    expect(h.studio.calls, isNot(contains('reset')));
    await tester.enterText(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      ),
      'LLM Research Engineer 2027',
    );
    await h.settle();
    await tester.tap(confirm);
    await h.settle();
    expect(h.studio.calls, contains('reset'));
  });

  testWidgets('removing the course returns to the library', (tester) async {
    final h = await pumpApp(tester);
    h.app.push(Screen.settings);
    await h.settle();
    await h.tap('Remove course');
    await h.tap('Remove');
    expect(h.app.route.screen, Screen.library);
    expect(find.text('Get course · 2.4 MB'), findsOneWidget);
  });

  testWidgets('R14.4: corrupt data shows recovery', (tester) async {
    final studio = FakeStudio()..corrupt = true;
    final h = await pumpApp(tester, studio: studio);
    expect(find.text('Your saved progress could not be read.'), findsOneWidget);
    await h.tap('Export data');
    await h.tap('Start fresh');
    expect(studio.calls, contains('startFresh'));
    expect(h.app.route.screen, Screen.course);
  });
}
