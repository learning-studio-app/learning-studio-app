import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/knowledge/topic_page.dart';
import 'package:learning_studio/papers/paper_panel.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';
import 'paper_panel_helpers.dart';
import 'papers_helpers.dart';

/// The reply limit is reached until the learner keeps going.
class _Limited extends PaperStudio {
  @override
  Stream<TurnEvent> paperTurn({
    required PaperTurnRequest request,
    String? apiKey,
  }) {
    if (request.pastLimit) {
      return super.paperTurn(request: request, apiKey: apiKey);
    }
    paperTurnRequests.add(request);
    return Stream.value(const TurnEvent.limitReached(replies: 40));
  }
}

/// A check is open elsewhere, so the turn is only the course's line.
class _Held extends PaperStudio {
  static const line = 'Answer the open check first.';
  @override
  Stream<TurnEvent> paperTurn({
    required PaperTurnRequest request,
    String? apiKey,
  }) async* {
    paperTurnRequests.add(request);
    final answer = said(MessageRole.teacher, line);
    (paperThreads[request.paperId] ??= []).add(answer);
    yield TurnEvent.done(messages: [answer]);
  }
}

Finder get _editor => find.widgetWithText(TextField, 'Your note');

Future<void> _write(Harness h, String words) async {
  await h.tester.enterText(_editor, words);
  await h.pumpPdf();
  await h.press(find.text('Save'));
}

Future<void> _contents(Harness h) => h.press(find.bySemanticsLabel('Contents'));

void main() {
  setUpAll(startPdfium);

  testWidgets('Note keeps the passage; Contents lists, edits and deletes it', (
    tester,
  ) async {
    final h = await reader(tester, model: null);
    await h.selectAll();
    final passage = h.pdf.selection!.text;
    await h.press(find.text('Note'));
    expect(find.textContaining('❝ p. 1 · '), findsWidgets);
    await _write(h, 'Check the scaling.');
    final note = h.studio.noteList.single;
    expect((note.paperId, note.page), (paperId, 1));
    expect(h.studio.calls, contains('savePaperNote $paperId'));
    expect(passage, isNotEmpty);
    expect(_editor, findsNothing);

    await _contents(h);
    expect(find.text('Notes'), findsOneWidget);
    await h.press(find.bySemanticsLabel('Note actions'));
    await h.press(find.text('Edit'));
    await _write(h, 'Scale by the root.');
    expect(h.studio.noteList.single.bodyMd, 'Scale by the root.');
    expect(h.studio.noteList.single.noteId, note.noteId);

    await _contents(h);
    await h.press(find.bySemanticsLabel('Note actions'));
    await h.press(find.text('Delete'));
    expect(find.text('Undo'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await h.pumpPdf();
    expect(h.studio.noteList, isEmpty);
    await h.leave();
  });

  testWidgets('a pin offers Ask, a note and removal, there and in Contents', (
    tester,
  ) async {
    final h = await reader(tester);
    await h.selectAll();
    await h.press(find.text('Pin'));
    await tester.pump(const Duration(seconds: 5));
    await h.pumpPdf();
    final pin = h.studio.paperRecords[paperId]!.pins.single;

    h.app.paper!.tapPin(pin);
    await h.pumpPdf();
    await h.press(find.text('Note'));
    await _write(h, 'From the pin.');
    expect(h.studio.noteList.single.page, pin.page);

    await _contents(h);
    await h.press(find.bySemanticsLabel('Pin actions'));
    await h.press(find.text('Ask about this'));
    expect(h.chat.attached!.pinId, pin.pinId);
    expect(h.chat.replyFocus.hasFocus, isTrue);

    await _contents(h);
    await h.press(find.bySemanticsLabel('Pin actions'));
    await h.press(find.text('Add note'));
    expect(_editor, findsOneWidget);
    await h.press(find.byIcon(Icons.close).last);
    expect(_editor, findsNothing);
    await h.leave();
  });

  testWidgets("a topic's note on a paper opens it at the page", (tester) async {
    final studio = PaperStudio();
    studio.topicPages['math.jacobian'] = const TopicPage(
      topicId: 'math.jacobian',
      title: 'Jacobian matrix',
      areaTitle: 'Calculus',
      courses: [],
      labels: [],
      stateWords: '',
      mixUp: false,
      whySummary: '',
      why: [],
      blocks: [],
      myNotes: [
        NoteView(
          noteId: 'N-1',
          title: 'About the scale',
          bodyMd: 'x',
          updatedAt: '2026-11-20T10:00:00Z',
          paperId: paperId,
          page: 2,
        ),
      ],
      text: '',
    );
    final h = await pumpApp(tester, studio: studio, size: laptop);
    unawaited(
      openTopic(
        tester.element(find.byType(Scaffold).first),
        'S-1',
        'math.jacobian',
      ),
    );
    await h.settle();
    await h.press(find.textContaining('About the scale'));
    await h.pumpPdf(() => h.app.route.screen == Screen.paper && h.pdf.ready);
    await h.pumpPdf(() => h.pdf.page == 2);
    await h.leave();
  });

  testWidgets('Keep going sends the same message past the limit', (
    tester,
  ) async {
    final studio = _Limited();
    final h = await reader(tester, studio: studio);
    await h.say('One more?');
    expect(find.textContaining('That is 40 model replies'), findsOneWidget);
    expect(find.text('One more?'), findsOneWidget);
    await h.press(find.text('Keep going'));
    await h.pumpPdf(() => !h.chat.busy);
    expect(studio.paperTurnRequests.last.pastLimit, isTrue);
    expect(studio.paperTurnRequests.last.message, 'One more?');
    expect(find.text('One more?'), findsOneWidget);
    expect(find.text(studio.reply), findsOneWidget);
    await h.say('And another?');
    expect(studio.paperTurnRequests.last.pastLimit, isTrue);
    await h.leave();
  });

  testWidgets('a held turn shows the course line and nothing else', (
    tester,
  ) async {
    final h = await reader(tester, studio: _Held());
    await h.say('What is the answer?');
    expect(find.text(_Held.line), findsOneWidget);
    expect(find.text('Stop'), findsNothing);
    await h.leave();
  });

  testWidgets('Back and Esc close the sheet before they leave the paper', (
    tester,
  ) async {
    final h = await reader(tester, size: phone);
    for (final back in [
      () => tester.binding.handlePopRoute(),
      () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
    ]) {
      h.chat.openPanel();
      await h.pumpPdf();
      expect(find.byType(PaperPanel), findsOneWidget);
      await back();
      await h.pumpPdf();
      expect(find.byType(PaperPanel), findsNothing);
      expect(h.app.route.screen, Screen.paper);
    }
    await tester.binding.handlePopRoute();
    await h.pumpPdf();
    expect(h.app.route.screen, isNot(Screen.paper));
  });
}
