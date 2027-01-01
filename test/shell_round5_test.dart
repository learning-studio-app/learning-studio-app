// Typing an address, a keyring that waits, header labels, a double click into
// a review, and what added time is called.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/widgets/controls.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_services.dart';
import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'providers_test.dart' show claude, enabled, field, openSettings, type;

const _local = 'Local server (Ollama, MLX, any OpenAI-compatible)';
const _title = 'LLM Research Engineer 2027';

/// A locked keyring: nothing answers.
class _Locked extends FakeSecrets {
  int calls = 0;

  @override
  Future<String?> read(String name) {
    calls++;
    return Completer<String?>().future;
  }
}

void main() {
  testWidgets('typing an address keeps the field as the key stops matching', (
    tester,
  ) async {
    final h = await openSettings(tester);
    await h.tap(claude);
    await type(h, 'Key', 'sk-ant-secret-1234');
    await h.tap('Save key');
    await h.tap('Advanced');
    await tester.ensureVisible(field('Address'));
    await tester.tap(field('Address'));
    await h.settle();
    const typed = 'https://api.anthropic.com.example.net';
    // One keystroke at a time, into whatever holds the keyboard.
    for (var n = 'https://api.anthropic.com'.length; n <= typed.length; n++) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: typed.substring(0, n),
          selection: TextSelection.collapsed(offset: n),
        ),
      );
      await h.settle();
    }
    expect(find.text(typed), findsOneWidget);
    // And back, to where the key belongs again.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: 'https://api.anthropic.com'),
    );
    await h.settle();
    expect(find.text('Key saved, ending 1234'), findsOneWidget);
    expect(find.text('https://api.anthropic.com'), findsOneWidget);
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: field('Address'),
              matching: find.byType(EditableText),
            ),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );
  });

  group('a keyring that waits', () {
    testWidgets('does not hold up the start, and is not asked', (tester) async {
      final store = _Locked();
      await pumpApp(tester, secureStore: store);
      expect(find.text('Start L01'), findsOneWidget);
      expect(store.calls, 0);
    });

    testWidgets('a local server is still usable', (tester) async {
      final h = await openSettings(tester, store: _Locked());
      await h.tap(_local);
      await type(h, 'Model', 'llama3.2');
      await h.tap('Test');
      await tester.pump(AppController.localKeyWait);
      await h.settle();
      expect(h.studio.keysSent, [null]);
      expect(enabled(tester, 'Use this model'), isTrue);
      await h.tap('Use this model');
      final key = h.app.activeKey();
      await tester.pump(AppController.localKeyWait);
      expect(await key, isNull);
    });
  });

  for (final size in [phone, tablet]) {
    testWidgets('header lines are read one by one at ${size.width}', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final h = await pumpApp(tester, size: size);
      expect(
        find.bySemanticsLabel('Teacher: from the course only.'),
        findsOneWidget,
      );
      if (size == tablet) {
        expect(find.bySemanticsLabel(_title), findsOneWidget);
      }
      h.app.go(Screen.course);
      await h.settle();
      for (final line in [
        _title,
        'A JAX-first path from autodiff to frontier systems',
        '0 of 24 lectures · 0 h of 48 h',
      ]) {
        expect(find.bySemanticsLabel(line), findsOneWidget, reason: line);
      }
      semantics.dispose();
    });
  }

  testWidgets('the second click of a double click picks nothing', (
    tester,
  ) async {
    final studio = FakeStudio()..todayAt(TodayStage.complete);
    studio.dueQuizIds = ['L01.Q01'];
    final h = await pumpApp(tester, size: laptop, studio: studio);
    // Where the first answer will be.
    h.app.push(Screen.session);
    await h.settle();
    final card = h.app.reviewRun!.cards!.single;
    final option = find.textContaining(
      card.quiz.choices.first,
      findRichText: true,
    );
    final at = tester.getCenter(option.first);
    h.app.back();
    await h.settle();

    await tester.tap(find.widgetWithText(AppButton, 'Review'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(h.app.route.screen, Screen.session);
    await tester.tapAt(at);
    await tester.pump();
    expect(h.app.reviewRun!.quiz.selected, isNull);
    await h.settle();
    await tester.tapAt(at);
    await h.settle();
    expect(h.app.reviewRun!.quiz.selected, 0);
  });

  testWidgets('a planned warm-up is called one, also with its gap closed', (
    tester,
  ) async {
    final studio = FakeStudio();
    await studio.ask(
      request: const AskRequest(
        seriesId: seriesId,
        lectureId: 'L01',
        segmentId: 'L01.S09',
        questionText: 'what is a jacobian?',
        requestId: 'r1',
      ),
    );
    final h = await pumpApp(tester, size: tablet, studio: studio);
    h.app.go(Screen.course);
    await h.settle();
    expect(find.text('+3 min warm-up'), findsOneWidget);
    expect(find.text('+6 min review'), findsOneWidget);

    studio.gaps.single.resolvedAt = '2027-01-13T09:00:00Z';
    for (final op in studio.ops.where((o) => o.lecture == 'L01')) {
      op.status = OpStatus.completed;
    }
    await h.app.refresh();
    h.app.version++;
    h.app.go(Screen.course);
    await h.settle();
    expect(find.text('+3 min warm-up'), findsOneWidget);
    expect(find.textContaining('min review'), findsNothing);
  });
}
