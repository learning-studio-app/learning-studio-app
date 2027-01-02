import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../widgets/controls.dart';
import '../widgets/loader.dart';
import '../src/rust/api/types.dart';
import 'menu.dart';
import 'paper_actions.dart';
import 'paper_chat.dart';
import 'page_text.dart';
import 'paper_controller.dart';
import 'paper_notes.dart';

/// The page's words in the reading type, one paragraph per block (R29.10).
class PaperTextView extends StatelessWidget {
  const PaperTextView({super.key, required this.paper});
  final PaperController paper;

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final page = paper.page;
    return ColoredBox(
      color: context.colors.paper,
      child: Loader<PageText?>(
        id: '${paper.file}:$page:${paper.pdf.ready}',
        version: 0,
        load: () => paper.pdf.pageText(page),
        builder: (context, text) => SelectionArea(
          child: SingleChildScrollView(
            controller: paper.textScroll,
            padding: EdgeInsets.all(layout.margin),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _blocks(context, text),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _blocks(BuildContext context, PageText? text) {
    final c = context.colors;
    final note = context.text.small.copyWith(color: c.ink3);
    if (text == null || text.isImage) {
      return [
        Text(
          'This page is a picture of text, so there are no words to show here. '
          'The page view has it.',
          style: context.text.label,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton(
            'Page view',
            kind: ButtonKind.outlined,
            onPressed: paper.toggleText,
          ),
        ),
      ];
    }
    final quotes = [
      for (final pin in paper.view.pins)
        if (pin.page == text.page && pin.quote.isNotEmpty) _flat(pin.quote),
    ];
    return [
      Text(
        'Text view shows the words only. Figures and formulas are in the page '
        'view.',
        style: note,
      ),
      const SizedBox(height: 16),
      for (final paragraph in text.paragraphs)
        _Paragraph(
          paragraph,
          notes: [
            for (final note in paper.notes)
              if (note.page == text.page &&
                  (note.quote?.trim().isNotEmpty ?? false) &&
                  _overlaps(_flat(paragraph), _flat(note.quote!)))
                note,
          ],
          onOpen: (note) => showPaperNote(context, paper, note: note),
          chat: paper.chat,
          onNote: () =>
              showPaperNote(context, paper, page: text.page, quote: paragraph),
          onAbout: (focus) async => paper.chat.about(
            Attached(
              page: text.page,
              text: paragraph,
              rects: await paper.pdf.locate(text.page, paragraph),
            ),
            focus,
          ),
          pinned: quotes.any((q) => _overlaps(_flat(paragraph), q)),
          onPin: () async => paper.pin(
            text.page,
            paragraph,
            // With rectangles, the page view highlights it too.
            await paper.pdf.locate(text.page, paragraph),
          ),
        ),
    ];
  }

  static String _flat(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

  static bool _overlaps(String paragraph, String quote) =>
      paragraph.contains(quote) || quote.contains(paragraph);
}

class _Paragraph extends StatelessWidget {
  const _Paragraph(
    this.text, {
    required this.chat,
    required this.onAbout,
    required this.onNote,
    required this.pinned,
    required this.onPin,
    required this.notes,
    required this.onOpen,
  });
  final String text;
  final PaperChat chat;
  final void Function(PaperFocus?) onAbout;
  final VoidCallback onNote;
  final bool pinned;
  final VoidCallback onPin;

  /// The notes on words of this paragraph.
  final List<NoteView> notes;
  final void Function(NoteView) onOpen;

  /// The paragraph, the noted words under a dashed line.
  TextSpan _words(BuildContext context) {
    final style = context.text.body;
    final marked = style.copyWith(
      decoration: TextDecoration.underline,
      decorationStyle: TextDecorationStyle.dashed,
      decorationColor: context.colors.ink2,
      decorationThickness: 1.5,
    );
    final ranges = <(int, int)>[];
    for (final note in notes) {
      // The same words, however their lines were broken.
      final words = note.quote!.trim().split(RegExp(r'\s+'));
      final found = RegExp(words.map(RegExp.escape).join(r'\s+'))
          .firstMatch(text);
      // A note on more than this paragraph marks all of it.
      ranges.add(found == null ? (0, text.length) : (found.start, found.end));
    }
    ranges.sort((a, b) => a.$1.compareTo(b.$1));
    final spans = <TextSpan>[];
    var at = 0;
    for (final (start, end) in ranges) {
      if (end <= at) continue;
      final from = start < at ? at : start;
      if (from > at) spans.add(TextSpan(text: text.substring(at, from)));
      spans.add(TextSpan(text: text.substring(from, end), style: marked));
      at = end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }

  void _copy() => Clipboard.setData(ClipboardData(text: text));

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget body = notes.isEmpty
        ? Text(text, style: context.text.body)
        : Text.rich(_words(context));
    if (pinned) {
      body = DecoratedBox(
        decoration: BoxDecoration(
          color: c.markTint,
          border: Border(bottom: BorderSide(color: c.mark, width: 2)),
        ),
        child: body,
      );
    }
    final explain = chat.hasModel
        ? () => onAbout(PaperFocus.explainAtLevel)
        : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Semantics(
              container: true,
              label: pinned ? 'pinned passage' : null,
              customSemanticsActions: {
                const CustomSemanticsAction(label: 'Ask'): () => onAbout(null),
                const CustomSemanticsAction(label: 'Explain'): ?explain,
                const CustomSemanticsAction(label: 'Pin'): onPin,
                const CustomSemanticsAction(label: 'Note'): onNote,
                const CustomSemanticsAction(label: 'Copy'): _copy,
              },
              child: body,
            ),
          ),
          for (final note in notes)
            SelectionContainer.disabled(
              child: AppIconButton(
                Icons.sticky_note_2_outlined,
                label: 'Note on this passage',
                onPressed: () => onOpen(note),
              ),
            ),
          SelectionContainer.disabled(
            child: PaperMenu(
              label: 'Paragraph actions',
              icon: Icons.more_horiz,
              entries: [
                ('Ask', () => onAbout(null)),
                ('Explain', explain),
                ('Pin', onPin),
                ('Note', onNote),
                ('Copy', _copy),
                ...moreEntries(chat, onAbout),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
