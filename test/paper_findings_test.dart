import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/lesson/message_box.dart';
import 'package:learning_studio/papers/paper_chat.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'helpers.dart';
import 'paper_panel_helpers.dart';
import 'papers_helpers.dart';

const _quote = 'A marble sorter weighs each marble';

class _Counting extends PaperStudio {
  int briefs = 0;

  @override
  Future<PaperBrief> paperBrief({required String paperId, bool? hasText}) {
    briefs++;
    return super.paperBrief(paperId: paperId, hasText: hasText);
  }
}

Future<void> _enter(WidgetTester tester) =>
    tester.sendKeyEvent(LogicalKeyboardKey.enter);

void main() {
  setUpAll(startPdfium);

  testWidgets('Enter before the last words have come in loses none of them', (
    tester,
  ) async {
    final h = await reader(tester);
    h.chat.focusReply();
    await h.pumpPdf();
    await tester.enterText(find.byKey(replyFieldKey), 'What is this page sa');
    await _enter(tester);
    await tester.pump(const Duration(milliseconds: 80));
    // The platform's text for the keys before Enter, arriving after it; the
    // soft keyboard's action on top asks for no second send.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: 'What is this page saying?'),
    );
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await _enter(tester);
    await h.pumpPdf(
      () => !h.chat.busy && h.papers.paperTurnRequests.isNotEmpty,
    );
    await h.pumpPdf();

    expect(h.papers.paperTurnRequests, hasLength(1));
    expect(
      h.papers.paperTurnRequests.single.message,
      'What is this page saying?',
    );
    expect(h.chat.draft, '');
    expect(
      tester.widget<TextField>(find.byKey(replyFieldKey)).controller!.text,
      '',
    );
    await h.leave();
  });

  testWidgets('an unsent draft is still there after leaving and Esc', (
    tester,
  ) async {
    final h = await reader(tester, size: phone);
    h.chat.openAsk();
    await h.pumpPdf();
    await tester.enterText(find.byKey(replyFieldKey), 'half a thought');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.pumpPdf();
    await h.leave();
    await h.read(paperId);
    expect(h.chat.draft, 'half a thought');
    await h.leave();
  });

  testWidgets('the way back and a pin in hand stand on the open sheet', (
    tester,
  ) async {
    final h = await reader(tester, size: phone);
    h.chat.openPanel();
    await h.pumpPdf();
    h.chat.goTo(2);
    await h.pumpPdf(() => h.pdf.page == 2);

    final chip = find.text('Back to page 1');
    expect(chip.hitTestable(), findsOneWidget);
    final sheet = tester.getRect(find.byKey(const ValueKey('sheet handle')));
    expect(tester.getRect(chip).bottom, lessThan(sheet.top));
    await h.press(chip);
    await h.pumpPdf(() => h.pdf.page == 1);
    await h.leave();
  });

  testWidgets("a jump to another page puts the pin's actions away", (
    tester,
  ) async {
    final h = await reader(tester);
    await h.app.paper!.pin(1, '', const []);
    await h.pumpPdf();
    h.app.paper!.tapPin(h.app.paper!.view.pins.single);
    await h.pumpPdf();
    expect(find.text('Remove pin'), findsOneWidget);
    h.app.paper!.goToPage(3);
    await h.pumpPdf(() => h.pdf.page == 3);
    expect(find.text('Remove pin'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await h.leave();
  });

  testWidgets('a note is marked on its page and opens from the mark, Contents '
      'and a link, with its passage and Go to page', (tester) async {
    final h = await reader(tester);
    await h.selectAll();
    await h.press(find.text('Note'));
    // A note taken from a selection does not stay attached to the next message.
    expect(h.chat.attached, isNull);
    await tester.enterText(find.byType(TextField).last, 'why sort at all');
    await h.pumpPdf();
    await h.press(find.text('Save'));
    await h.pumpPdf(() => h.app.paper!.noteMarks.isNotEmpty);
    final mark = h.app.paper!.noteMarks.single;
    await h.pumpPdf(() => h.app.paper!.noteMarks.single.rects.isNotEmpty);

    Future<void> opened() async {
      // Read first: no fields until Edit.
      expect(find.text('Edit'), findsOneWidget);
      expect(
        find.widgetWithText(TextField, 'why sort at all'),
        findsNothing,
      );
      final words = h.studio.noteList.single.quote;
      expect(find.text('❝ p. 1 · $words'), findsOneWidget);
      expect(
        find.textContaining('why sort at all', findRichText: true),
        findsOneWidget,
      );
    }

    // The sign in the margin.
    await h.press(find.byKey(ValueKey('note sign ${mark.id}')));
    await opened();
    h.app.paper!.goToPage(2);
    await h.press(find.text('Go to page'));
    await h.pumpPdf(() => h.pdf.page == 1);
    expect(find.text('Edit'), findsNothing);

    // Contents.
    await h.press(find.bySemanticsLabel('Contents'));
    await h.press(find.text('why sort at all'));
    await opened();
    await h.press(find.bySemanticsLabel('Close note').last);

    // Search and topic pages open the paper for the note.
    await h.leave();
    h.app.openPaper(paperId, page: 1, note: (notes) => notes.firstOrNull);
    await h.pumpPdf(() => find.text('Edit').evaluate().isNotEmpty);
    await opened();
    await h.press(find.text('Edit'));
    expect(find.text('Edit note'), findsOneWidget);
    expect(
      find.widgetWithText(TextField, 'why sort at all'),
      findsOneWidget,
    );
    await h.press(find.bySemanticsLabel('Close note').last);
    await h.leave();
  });

  testWidgets('deleting a note shows Undo above the message box', (
    tester,
  ) async {
    final h = await reader(tester);
    await h.studio.savePaperNote(
      paperId: paperId,
      title: 'N',
      bodyMd: 'body',
      page: 1,
    );
    await h.app.refresh();
    await h.pumpPdf(() => h.app.paper!.noteMarks.isNotEmpty);
    h.app.deleteNoteWithUndo('N-1', () async => true);
    await h.pumpPdf();
    expect(
      tester.getRect(find.text('Undo')).bottom,
      lessThan(tester.getRect(find.byKey(messageBoxKey)).top),
    );
    expect(h.app.paper!.noteMarks, isEmpty);
    await tester.pump(const Duration(seconds: 6));
    await h.leave();
  });

  testWidgets(
    'Pin page is in the menu, and a pinned selection leaves the chip',
    (tester) async {
      final h = await reader(tester);
      await h.press(find.bySemanticsLabel('Paper menu'));
      await h.press(find.text('Pin page'));
      await h.pumpPdf(() => h.app.paper!.view.pins.isNotEmpty);
      expect(h.app.paper!.view.pins.single.quote, '');
      await tester.pump(const Duration(seconds: 5));
      await h.pumpPdf();

      await h.selectAll();
      expect(h.chat.attached, isNotNull);
      await h.press(find.text('Pin'));
      await h.pumpPdf(() => h.app.paper!.view.pins.length == 2);
      expect(h.chat.attached, isNull);

      // Chosen with Ask, it stays.
      h.chat.about(Attached(page: 1, text: _quote));
      await h.pumpPdf();
      await h.app.paper!.pin(1, _quote, const []);
      await h.pumpPdf();
      expect(h.chat.attached, isNotNull);
      await tester.pump(const Duration(seconds: 5));
      await h.leave();
    },
  );

  testWidgets('the cards of a reply are rows, the concept opening to more', (
    tester,
  ) async {
    final studio = PaperStudio();
    studio.paperThreads[paperId] = [
      studio.said(
        MessageRole.teacher,
        'Here.',
        model: true,
        cards: const [
          Card.pageLink(page: 3, label: 'page 3'),
          Card.passage(
            pinId: 'p',
            page: 1,
            quote:
                'We weigh marbles on a two pan balance and sort them by mass',
          ),
        ],
      ),
    ];
    final h = await reader(tester, studio: studio, size: phone);
    h.chat.openPanel();
    await h.pumpPdf();
    expect(find.text('p. 3'), findsOneWidget);
    for (final name in ['Page link', 'Passage']) {
      expect(
        tester.getSize(find.bySemanticsLabel(name).first).height,
        lessThanOrEqualTo(56),
        reason: name,
      );
    }
    await h.leave();
  });

  testWidgets('the brief is read again when the model or page count changes, '
      'and offers a model once', (tester) async {
    final studio = _Counting();
    final h = await reader(tester, studio: studio, model: null);
    h.chat.openPanel();
    await h.pumpPdf();
    expect(find.text('Set up a model'), findsOneWidget);
    expect(find.textContaining('set up a model'), findsNothing);
    final asked = studio.briefs;
    await h.app.saveSettings(
      providers: [local],
      activeProvider: () => local.kind,
    );
    await h.pumpPdf();
    expect(studio.briefs, greaterThan(asked));
    expect(find.text('Set up a model'), findsNothing);
    await h.leave();
  });

  testWidgets('at 200% on a phone the conversation keeps room', (tester) async {
    final studio = PaperStudio();
    studio.paperThreads[paperId] = [
      studio.said(
        MessageRole.teacher,
        'Here.',
        model: true,
        suggestions: const ['Why scale it?', 'Derive it', 'Show an example'],
      ),
    ];
    final h = await pumpApp(tester, size: phone, studio: studio, textScale: 2);
    await h.app.saveSettings(
      providers: [local],
      activeProvider: () => local.kind,
      introSeen: true,
    );
    await h.read(paperId);
    h.chat.openPanel();
    await h.pumpPdf();
    final room = tester.getSize(find.byKey(const ValueKey('paper thread')));
    expect(room.height, greaterThan(150));
    expect(tester.takeException(), isNull);
    await h.leave();
  });
}
