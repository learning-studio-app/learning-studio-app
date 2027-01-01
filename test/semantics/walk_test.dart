import 'package:flutter/foundation.dart';

import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/widgets/track_slider.dart';

import '../helpers.dart';
import '../lesson_helpers.dart';
import 'engine_binding.dart';

/// iOS empties the accessibility tree for good when an update refers to a node
/// it was never sent (flutter/flutter#194541). Flutter 3.47 does that for a
/// node grafted into another part of the tree, which `OverlayPortal` asks for.
/// Newer SDKs no longer send the dangling reference, so this also asks that
/// nothing on these pages is grafted at all.
void expectWholeTree(WidgetTester tester, String at) {
  expect(tester.takeException(), isNull, reason: at);
  expect([...updateFaults, ...faults()], isEmpty, reason: at);
  expect(
    sent.values.where((n) => n.traversalParent > 0),
    isEmpty,
    reason: '$at: grafted nodes',
  );
}

void main() {
  setUp(() {
    sent.clear();
    updateFaults.clear();
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('animation steps keep the whole tree at $scale', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final semantics = tester.ensureSemantics();
      final h = await pumpApp(tester, textScale: scale);
      h.studio.mediaCached.addAll(['L01.M1', 'L01.M2']);
      // The first frames, before the library has loaded, are nearly empty.
      updateFaults.clear();

      for (final step in [7, 8, 9, 22, 8]) {
        await h.study(step);
        await h.toEnd();
        if (find.text('Just show me').hitTestable().evaluate().isNotEmpty) {
          await h.tap('Just show me');
        }
        expectWholeTree(tester, 'step $step');
        for (final part in [0.0, 1.0, 0.0]) {
          h.page.jumpTo(h.page.maxScrollExtent * part);
          await h.settle();
          expectWholeTree(tester, 'step $step scrolled $part');
        }
        h.app.study!.openAsk();
        await h.settle();
        expectWholeTree(tester, 'step $step drawer');
        h.app.study!.closeAsk();
        await h.settle();
        await h.resize(const Size(844, 390));
        expectWholeTree(tester, 'step $step landscape');
        await h.resize(phone);
        expectWholeTree(tester, 'step $step portrait');
      }
      semantics.dispose();
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('the reading size slider is read, adjusted and not grafted', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final semantics = tester.ensureSemantics();
    final h = await pumpApp(tester);
    await h.tapLabel('Settings');
    final slider = find.byType(TrackSlider);
    await tester.ensureVisible(slider);
    await h.settle();
    updateFaults.clear();
    final size = h.app.settings.readingSize;
    expect(
      tester.getSemantics(slider),
      isSemantics(
        isSlider: true,
        value: 'Reading size ${size + 1} of 5',
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
    tester.platformDispatcher.onSemanticsActionEvent!(
      SemanticsActionEvent(
        type: SemanticsAction.increase,
        viewId: tester.view.viewId,
        nodeId: tester.getSemantics(slider).id,
      ),
    );
    await h.settle();
    expect(h.app.settings.readingSize, size + 1);
    await tester.tapAt(tester.getRect(slider).centerLeft + const Offset(2, 0));
    await h.settle();
    expect(h.app.settings.readingSize, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    expectWholeTree(tester, 'settings');
    semantics.dispose();
    debugDefaultTargetPlatformOverride = null;
  });
}
