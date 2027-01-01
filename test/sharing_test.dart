// What a model on a network may read (R30.14, UX §7.10.7).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/knowledge/sharing_sheet.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';

const _question =
    'May Claude read your topic pages, your About you page and your notes for '
    "the lesson you're in?";
const _yes = "Yes, for this lesson's pages and notes";

const _cloud = TeacherSharing(
  provider: ProviderKind.claude,
  host: HostClass.internet,
  needsChoice: true,
  choice: ShareChoice.notAsked,
);

FakeStudio _studio([TeacherSharing sharing = _cloud]) => FakeStudio()
  ..sharing = sharing
  ..preview = const LearnerPreview(
    paused: false,
    workedOut: 'Jacobian matrix: not used for a while.',
    pagesAndNotes: 'My own words about rows.',
    pagesSent: false,
  );

Future<Harness> _lesson(
  WidgetTester tester, {
  Size size = phone,
  FakeStudio? studio,
  double textScale = 1,
}) async {
  final h = await pumpApp(
    tester,
    size: size,
    studio: studio ?? _studio(),
    textScale: textScale,
  );
  await h.app.saveSettings(
    providers: const [
      ProviderProfile(
        kind: ProviderKind.claude,
        baseUrl: 'https://api.anthropic.com',
        model: 'claude-opus-5-6',
      ),
    ],
    activeProvider: () => ProviderKind.claude,
  );
  await h.study(2);
  return h;
}

/// Closes the question the lesson's own first turn may have asked.
Future<void> _close(Harness h) async {
  if (find.byType(BottomSheet).evaluate().isEmpty) return;
  await h.tester.tapAt(const Offset(10, 10));
  await h.settle();
}

Future<void> _ask(Harness h) async {
  unawaited(askSharing(h.app.navigatorKey.currentContext!, h.app.study!));
  await h.settle();
}

void main() {
  testWidgets('what is sent reads as headed text, the exact text folded', (
    tester,
  ) async {
    const sent =
        '<learner_context>\n<beliefs>\nRows &amp; columns.\n</beliefs>\n'
        '</learner_context>';
    final studio = _studio()
      ..preview = const LearnerPreview(
        paused: false,
        workedOut: sent,
        pagesAndNotes:
            '<topic_page>\nTopic: Softmax\n\nx &lt; 1\n</topic_page>',
        pagesSent: false,
      );
    final h = await _lesson(tester, studio: studio);
    await h.tap('Show exactly what is sent');
    expect(find.text('Rows & columns.'), findsOneWidget);
    expect(find.text('Topic page: Softmax'), findsOneWidget);
    expect(find.text('x < 1'), findsOneWidget);
    expect(find.textContaining('<beliefs>'), findsNothing);
    await h.tap('Show the exact text');
    expect(find.textContaining('<beliefs>'), findsOneWidget);
  });

  for (final size in [phone, laptop]) {
    testWidgets('asked once, with the server named ($size)', (tester) async {
      final h = await _lesson(tester, size: size);
      await _ask(h);
      expect(find.text(_question), findsOneWidget);
      expect(find.text('It goes to api.anthropic.com.'), findsOneWidget);
      // Neither answer is easier than the other.
      Size button(String label) => tester.getSize(
        find
            .ancestor(of: find.text(label), matching: find.byType(Container))
            .first,
      );
      expect(button(_yes), button('No'));
      await h.tap('No');
      expect(h.studio.knowledgeCalls, contains('setTeacherSharing false'));
      expect(find.text(_question), findsNothing);
      await _ask(h);
      expect(find.text(_question), findsNothing);
    });
  }

  testWidgets('closed without an answer, nothing is chosen', (tester) async {
    final h = await _lesson(tester);
    await _ask(h);
    await tester.tapAt(const Offset(10, 10));
    await h.settle();
    expect(find.text(_question), findsNothing);
    expect(
      h.studio.knowledgeCalls,
      isNot(contains(startsWith('setTeacherSharing'))),
    );
  });

  testWidgets('not asked for a model on this device, or when paused', (
    tester,
  ) async {
    final h = await _lesson(
      tester,
      studio: _studio(
        const TeacherSharing(
          provider: ProviderKind.local,
          host: HostClass.thisDevice,
          needsChoice: false,
          choice: ShareChoice.notAsked,
        ),
      ),
    );
    await _ask(h);
    expect(find.byType(BottomSheet), findsNothing);
    h.studio.sharing = _cloud;
    h.studio.isPaused = true;
    await _ask(h);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('what is sent, from the question', (tester) async {
    final h = await _lesson(tester);
    await _ask(h);
    await h.tap('Show exactly what is sent');
    expect(find.text('About you'), findsOneWidget);
    expect(find.text('Jacobian matrix: not used for a while.'), findsOneWidget);
    expect(
      find.text(
        'Your pages and notes for this lesson (sent only if you agree) · '
        'Not sent',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Never sent'), findsOneWidget);
    await h.tap('Close');
    await h.tap(_yes);
    expect(h.studio.knowledgeCalls, contains('setTeacherSharing true'));
  });

  testWidgets('changed in Settings and at the foot of Your topics', (
    tester,
  ) async {
    final h = await _lesson(tester);
    await _close(h);
    h.app.push(Screen.settings);
    await h.settle();
    expect(find.text(_question), findsOneWidget);
    expect(find.textContaining('Not answered yet'), findsOneWidget);
    await h.tap(_yes);
    expect(h.studio.sharing.choice, ShareChoice.yes);
    expect(find.textContaining('Not answered yet'), findsNothing);
    await h.tap('Your topics');
    await h.tap('No');
    expect(h.studio.sharing.choice, ShareChoice.no);
  });

  testWidgets('large text fits', (tester) async {
    final h = await _lesson(tester, textScale: 2);
    await _ask(h);
    expect(tester.takeException(), isNull);
    await h.tap('Show exactly what is sent');
    expect(tester.takeException(), isNull);
  });
}
