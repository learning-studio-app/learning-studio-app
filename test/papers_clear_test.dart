// Clear this paper's conversation (PLAN slice 8b).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'papers_helpers.dart';

void main() {
  setUpAll(startPdfium);

  testWidgets("clearing a paper's conversation asks first and keeps the pins", (
    tester,
  ) async {
    final studio = FakeStudio()..addTestPaper();
    const cleared = 'clearPaperThread arxiv-1706.03762';
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.read();
    Future<void> press(Finder finder) async {
      await tester.ensureVisible(finder);
      await h.pumpPdf();
      await tester.tap(finder);
      await h.pumpPdf();
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await h.pumpPdf();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await h.pumpPdf();
    final item = find.text("Clear this paper's conversation");

    await press(item);
    expect(find.textContaining('pins and notes'), findsOneWidget);
    await press(find.text('Cancel'));
    expect(studio.calls, isNot(contains(cleared)));

    await press(item);
    await press(find.text('Clear'));
    expect(studio.calls.where((c) => c == cleared), hasLength(1));
    expect(item, findsNothing);
    final pins = studio.paperRecords['arxiv-1706.03762']!.pins;
    expect(pins, hasLength(1));
    await h.leave();
  });
}
