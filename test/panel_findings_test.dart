// What the panel review found.
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/lesson/ask_bar.dart';
import 'package:learning_studio/lesson/message_box.dart';
import 'package:learning_studio/lesson/panel_thread.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/widgets/teacher_mark.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'lesson_helpers.dart';

Finder containing(String text) => find.textContaining(text, findRichText: true);

final long = List.filled(30, 'Rows are outputs.').join(' ');

Future<Harness> open(
  WidgetTester tester,
  FakeStudio studio, {
  Size size = phone,
  int step = 9,
}) async {
  final h = await pumpApp(tester, size: size, studio: studio);
  await h.study(step);
  h.app.study!.openAsk();
  await h.settle();
  return h;
}

/// Lets a held or paced reply get on without waiting for it to end.
Future<void> some(WidgetTester tester, [int times = 5]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('1: reopened, the panel is at this step, not where it was left', (
    tester,
  ) async {
    final studio = FakeStudio()..useModel();
    studio.replies[TurnKind.answer] = '$long The very end.';
    final h = await open(tester, studio, step: 8);
    await h.reply('first long');
    h.app.study!.collapsePanel();
    await h.app.study!.goTo(h.app.study!.index + 1);
    await h.settle();
    h.app.study!.openAsk();
    await h.settle();
    await h.reply('second long');
    await tester.drag(find.byType(PanelThread), const Offset(0, 3000));
    await h.settle();
    h.app.study!.collapsePanel();
    await h.settle();
    await h.app.study!.goTo(h.app.study!.index + 1);
    await h.settle();
    await h.app.study!.goTo(h.app.study!.index - 1);
    await h.settle();
    await tester.tap(find.byKey(askBarKey));
    await h.settle();
    expect(find.text('Step 9 · here').hitTestable(), findsOneWidget);
  });

  testWidgets('2: a reply left behind can still be stopped, and what is asked '
      'next is on screen', (tester) async {
    final studio = FakeStudio()..useModel();
    studio.replies[TurnKind.answer] = '$long $long';
    final h = await open(tester, studio);
    studio.pace = const Duration(milliseconds: 20);
    await tester.enterText(find.byKey(replyFieldKey), 'what is a jacobian');
    await some(tester, 1);
    await tester.tap(find.bySemanticsLabel('Send'));
    await some(tester, 3);
    final study = h.app.study!;
    study.collapsePanel();
    await study.goTo(study.index + 1);
    await some(tester);
    // The closed bar says a reply is on its way.
    expect(find.text('Replying…'), findsOneWidget);
    await tester.tap(find.byKey(askBarKey));
    await some(tester);
    expect(find.bySemanticsLabel('Stop'), findsOneWidget);
    study.setDraft('and the next one');
    await study.send();
    await some(tester);
    expect(find.text('and the next one').hitTestable(), findsOneWidget);
    // Still there after turning the page again, marked as waiting.
    await study.goTo(study.index + 1);
    await some(tester);
    study.openPanel();
    await some(tester);
    expect(find.bySemanticsLabel('Stop'), findsOneWidget);
    expect(find.bySemanticsLabel('Withdraw queued message'), findsOneWidget);
    await h.settle();
  });

  testWidgets('3: with a model set up a failed turn says what failed', (
    tester,
  ) async {
    final studio = FakeStudio()..useModel();
    final h = await open(tester, studio);
    studio.turnFails = FailureKind.offline;
    await h.reply('asdf qwer');
    expect(containing("I can't read free text without a model"), findsNothing);
    expect(containing('offline'), findsWidgets);
    expect(find.text('Choose a concept'), findsOneWidget);
  });

  testWidgets('4: answered from the course, it offers no Try again', (
    tester,
  ) async {
    final studio = FakeStudio();
    final h = await open(tester, studio);
    await h.reply('what is a jacobian');
    await tester.pumpWidget(const SizedBox());
    studio.useModel();
    await open(tester, studio);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('4: after Try again the reply is in view', (tester) async {
    final studio = FakeStudio()..useModel();
    final h = await open(tester, studio);
    studio.turnFails = FailureKind.offline;
    await h.reply('first question');
    studio.turnFails = null;
    studio.replies[TurnKind.answer] = '$long $long';
    await h.reply('second question');
    await h.reply('third question');
    // Read again later: the first still has no answer.
    await tester.pumpWidget(const SizedBox());
    await open(tester, studio);
    studio.replies[TurnKind.answer] = 'Here is the late answer.';
    await tester.scrollUntilVisible(
      find.text('Try again'),
      -200,
      scrollable: find
          .descendant(
            of: find.byType(PanelThread),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(
      containing('Here is the late answer.').hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('5: a welcome after a reply has its own name row', (
    tester,
  ) async {
    final studio = FakeStudio()..useModel();
    final h = await open(tester, studio, size: laptop);
    await h.reply('what is a jacobian');
    final before = find.byType(TeacherMark).evaluate().length;
    h.app.study!.greet();
    await h.settle();
    final welcome = containing('Good to see you');
    expect(welcome, findsWidgets);
    expect(find.byType(TeacherMark).evaluate().length, before + 1);
  });

  testWidgets('6: a dropped reply stays, with what failed', (tester) async {
    final studio = FakeStudio()..useModel();
    final h = await open(tester, studio);
    studio
      ..turnFails = FailureKind.offline
      ..dropsMidReply = true;
    await h.reply('what is a jacobian');
    expect(containing('A Jacobian collects'), findsOneWidget);
    expect(containing('Interrupted'), findsOneWidget);
    expect(find.text('Try again'), findsWidgets);
    expect(containing('offline'), findsWidgets);
  });
}
