// Faults found by hand on iPhone and iPad, one test or more each.

import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/lesson/conversation_drawer.dart';
import 'package:learning_studio/lesson/reply_field.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'lesson_helpers.dart';

const iphone = Size(390, 844);
const landscape = Size(844, 390);
const ipad = Size(820, 1180);
const ios = TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS});

Finder get back => find.bySemanticsLabel('Back').hitTestable();
Finder containing(String text) => find.textContaining(text, findRichText: true);

/// The teacher's question under a page that is simply read.
Finder get prompt =>
    find.text('Ready to go on, or is something unclear?').hitTestable();
Finder get gatePrompt =>
    find.text('A guess is fine. Being wrong here is useful.').hitTestable();

Future<void> keyboard(Harness h, double height) async {
  h.tester.view.viewInsets = FakeViewPadding(bottom: height);
  addTearDown(h.tester.view.resetViewInsets);
  await h.settle();
}

Future<void> fling(Harness h, [double speed = 5000]) => h.tester.flingFrom(
  Offset(
    h.tester.view.physicalSize.width / 2,
    h.tester.view.physicalSize.height * .6,
  ),
  const Offset(0, -300),
  speed,
);

/// Flings to the end and past it; the page must come to rest there without
/// setting off again.
Future<void> flingToEnd(Harness h) async {
  h.page.jumpTo(0);
  await h.settle();
  for (var i = 0; i < 30 && h.page.extentAfter > 0; i++) {
    await fling(h);
    await h.settle();
  }
  await fling(h, 8000);
  var arrived = false;
  for (var i = 0; i < 120; i++) {
    await h.tester.pump(const Duration(milliseconds: 16));
    final past = h.page.pixels - h.page.maxScrollExtent;
    if (arrived) {
      expect(past, greaterThan(-1), reason: 'sprang back up, frame $i');
    }
    arrived = arrived || past >= 0;
  }
  await h.settle();
  expect(h.page.pixels, moreOrLessEquals(h.page.maxScrollExtent, epsilon: 1));
}

void main() {
  for (final end in const [false, true]) {
    testWidgets('a: the first tap on the field opens the keyboard'
        '${end ? ' at the end of a page' : ''}', (tester) async {
      final h = await pumpApp(tester, size: iphone);
      await h.study(9);
      if (end) await h.toEnd();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tap(find.byKey(replyFieldKey));
      await h.settle();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(h.app.study!.replyFocus.hasPrimaryFocus, isTrue);
    }, variant: ios);
  }

  testWidgets('b: flings rest at the end of a long page, prompt in view', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: iphone);
    await h.study(9);
    expect(h.page.maxScrollExtent, greaterThan(300));
    await flingToEnd(h);
    expect(back, findsNothing);
    expect(prompt, findsOneWidget);
  }, variant: ios);

  testWidgets('b: and of a prediction page', (tester) async {
    final h = await pumpApp(tester, size: const Size(390, 560));
    await h.study(8);
    expect(h.page.maxScrollExtent, greaterThan(100));
    await flingToEnd(h);
    expect(gatePrompt, findsOneWidget);
  }, variant: ios);

  testWidgets('c: the prompt does not follow onto the top of the next page', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: iphone);
    await h.study(7);
    await h.toEnd();
    expect(prompt, findsOneWidget);
    await h.app.study!.goTo(h.app.study!.index + 2);
    await h.settle();
    expect(h.page.pixels, 0);
    expect(h.page.extentAfter, greaterThan(20));
    expect(prompt, findsNothing);
  }, variant: ios);

  for (final pace in Pace.values) {
    testWidgets('d: landscape with the keyboard keeps the thread, $pace', (
      tester,
    ) async {
      final h = await pumpApp(tester, size: landscape);
      await h.app.saveSettings(pace: pace);
      await h.study(9);
      h.app.study!.openAsk();
      await h.settle();
      final editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      await keyboard(h, 200);
      expect(tester.state(find.byType(EditableText)), same(editable));
      expect(tester.testTextInput.isVisible, isTrue);
      final thread = tester.getSize(
        find
            .descendant(
              of: find.byType(ConversationDrawer),
              matching: find.byType(SingleChildScrollView),
            )
            .first,
      );
      expect(thread.height, greaterThanOrEqualTo(120));
      expect(find.bySemanticsLabel('Close conversation'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(replyFieldKey)).bottom,
        lessThanOrEqualTo(190),
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final (how, act) in <(String, Future<void> Function(Harness))>[
    ('tap', (h) => h.tester.tapAt(const Offset(195, 200))),
    (
      'drag',
      (h) => h.tester.dragFrom(const Offset(195, 300), const Offset(0, -120)),
    ),
  ]) {
    testWidgets('e: a $how on the page puts the keyboard away', (tester) async {
      final h = await pumpApp(tester, size: iphone);
      await h.study(9);
      await tester.tap(find.byKey(replyFieldKey));
      await h.settle();
      await keyboard(h, 336);
      expect(back, findsNothing);
      await act(h);
      await h.settle();
      expect(h.app.study!.replyFocus.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      await keyboard(h, 0);
      if (how == 'tap') expect(back, findsOneWidget);
    }, variant: ios);
  }

  testWidgets('f: the conversation can be expanded on touch', (tester) async {
    final h = await pumpApp(tester, size: ipad);
    await h.study(9);
    h.app.study!.openDrawer();
    await h.settle();
    final half = tester.getSize(find.byType(ConversationDrawer)).height;
    await h.tapLabel('Expand conversation');
    expect(
      tester.getSize(find.byType(ConversationDrawer)).height,
      greaterThan(half),
    );
    await h.tapLabel('Shrink conversation');
    expect(tester.getSize(find.byType(ConversationDrawer)).height, half);
  }, variant: ios);

  testWidgets('g: a review is named for the concept its opening names', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: iphone);
    await h.study(9);
    await h.app.study!.openLost();
    await h.app.study!.chooseLost('math.jacobian');
    await h.study(9);
    final stop = h.app.study!.items[h.app.study!.index + 1];
    final items = (stop as TimelineItem_Stop).field0.items;
    // The warm-up on something else comes first, as the core orders them.
    final warmup = items.first;
    final items2 = [
      OpView(
        opId: 'O-lead',
        gapId: warmup.gapId,
        kind: OpKind.check,
        status: OpStatus.active,
        title: 'Lead-in',
        bodyMd: '',
        estMin: 1,
        concept: const ConceptRef(conceptId: 'x', title: 'Dot product'),
        resources: const [],
        quizzes: const [],
        diagnostic: false,
      ),
      ...items,
    ];
    items
      ..clear()
      ..addAll(items2);
    h.app.study!.closeAsk();
    await h.settle();
    await h.toEnd();
    expect(containing('review of Jacobian matrix'), findsOneWidget);
    expect(containing('review of Dot product'), findsNothing);
  });

  testWidgets('h: coming back mid-page starts at the re-entry line', (
    tester,
  ) async {
    final studio = FakeStudio()
      ..position = 'L01.S09'
      ..reentry = true;
    await studio.setScrollOffset(seriesId: 's', itemId: 'L01.S09', offset: 400);
    final h = await pumpApp(tester, size: iphone, studio: studio);
    await h.arrive(Screen.today, 9);
    expect(h.page.pixels, 0);
    expect(containing('Picking up at step 9').hitTestable(), findsOneWidget);
    // Once seen, the place is kept like any other.
    h.page.jumpTo(250);
    await h.settle();
    await h.app.study!.next();
    h.app.study!.previous();
    await h.settle();
    expect(h.page.pixels, 250);
  });

  testWidgets('i: the short explanation is cut to four lines', (tester) async {
    // Cut at every width, not only on a phone.
    final h = await pumpApp(tester, size: laptop);
    await h.study(9);
    h.app.study!.openAsk();
    await h.settle();
    await h.reply('what is a jacobian');
    final text = find.descendant(
      of: find.byType(ConversationDrawer),
      matching: find.textContaining('For f: ℝⁿ'),
    );
    expect(tester.widget<Text>(text).maxLines, 4);
    await h.tap('More');
    expect(find.text('More'), findsNothing);
  });
}
