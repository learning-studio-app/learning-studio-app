import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../knowledge/note_places.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/loader.dart';
import 'details.dart';
import 'menu.dart';
import 'paper_chat.dart';
import 'paper_controller.dart';
import 'paper_notes.dart';
import 'picture_marks.dart';
import '../widgets/markdown/maths.dart';

/// Contents: Sections, Pinned and Details. A left sheet 320 wide, the whole
/// screen on a phone. [details] opens it at Details.
Future<void> showContents(
  BuildContext context,
  PaperController paper, {
  bool details = false,
}) {
  final layout = context.layout;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close contents',
    barrierColor: const Color(0x66000000),
    transitionDuration: layout.motion(200),
    pageBuilder: (_, _, _) => Align(
      alignment: Alignment.centerLeft,
      child: SizedBox(
        width: layout.compact ? double.infinity : 320,
        height: double.infinity,
        child: _Contents(paper: paper, details: details),
      ),
    ),
    transitionBuilder: (_, animation, _, child) => SlideTransition(
      position: Tween(
        begin: const Offset(-1, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOut)),
      child: child,
    ),
  );
}

/// "§3.2 Attention" for a numbered section, the title otherwise.
String sectionLabel(PaperSection section) =>
    RegExp(r'^(\d+|[A-Z])(\.\d+)*\.?\s').hasMatch(section.title)
    ? '§${section.title}'
    : section.title;

class _Contents extends StatefulWidget {
  const _Contents({required this.paper, required this.details});
  final PaperController paper;
  final bool details;

  @override
  State<_Contents> createState() => _ContentsState();
}

class _ContentsState extends State<_Contents> {
  final _details = GlobalKey();
  PaperController get paper => widget.paper;

  @override
  void initState() {
    super.initState();
    if (!widget.details) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _details.currentContext;
      if (target != null) Scrollable.ensureVisible(target);
    });
  }

  void _go(int page) {
    Navigator.pop(context);
    paper.goToPage(page);
  }

  /// Closes the sheet, then does [then] over the reader.
  void _leave(void Function(BuildContext context) then) {
    final navigator = Navigator.of(context)..pop();
    then(navigator.context);
  }

  Widget _note(NoteView note) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Tappable(
          onTap: () =>
              _leave((context) => showPaperNote(context, paper, note: note)),
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  noteName(note),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall,
                ),
                Text(
                  !paper.picture
                      ? 'p. ${note.page}'
                      : switch (markNumber(paper.marks, noteId: note.noteId)) {
                          0 => 'Whole picture',
                          final i => 'Mark $i',
                        },
                  style: context.text.meta,
                ),
              ],
            ),
          ),
        ),
      ),
      PaperMenu(
        label: 'Note actions',
        icon: Icons.more_horiz,
        entries: [
          (
            'Edit',
            () => _leave(
              (context) =>
                  showPaperNote(context, paper, note: note, edit: true),
            ),
          ),
          ('Delete', () => _leave((_) => deletePaperNote(paper, note))),
        ],
      ),
    ],
  );

  Future<void> _remove() async {
    final app = paper.app;
    final navigator = Navigator.of(context);
    if (!await removePaper(context, app, paper.paperId)) return;
    navigator.pop();
    app.back();
  }

  Future<void> _clear() async {
    final app = paper.app;
    final navigator = Navigator.of(context);
    final yes = await confirm(
      context,
      message:
          'Clear the conversation for this paper? Your pins and notes are not '
          'affected.',
      action: 'Clear',
    );
    if (!yes) return;
    final done = await app.mutate(
      () => app.studio.clearPaperThread(paperId: paper.paperId),
      'The conversation could not be cleared.',
    );
    if (done && mounted) navigator.pop();
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: context.text.small.copyWith(color: context.colors.ink2),
      ),
    ),
  );

  Widget _empty(String text) => Text(
    text,
    style: context.text.label.copyWith(color: context.colors.ink2),
  );

  Widget _section(PaperSection section) => Tappable(
    onTap: section.page == null ? null : () => _go(section.page!),
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              [
                plainLabel(context, sectionLabel(section)),
                if (section.page != null) 'p. ${section.page}',
              ].join(' · '),
              style: context.text.label,
            ),
          ),
          if (section.done)
            Icon(
              Icons.check,
              size: 20,
              color: context.colors.success,
              semanticLabel: 'done',
            ),
        ],
      ),
    ),
  );

  Widget _mark(int number, Mark mark) => Tappable(
    onTap: () {
      Navigator.pop(context);
      paper.selectMark(mark.id);
    },
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        [
          'Mark $number',
          if (mark.note case final note?) noteName(note),
        ].join(' · '),
        style: context.text.bodySmall,
      ),
    ),
  );

  Widget _pin(PaperPin pin) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Tappable(
          onTap: () => _go(pin.page),
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pin.quote.isEmpty ? 'Whole page' : '❝ ${pin.quote}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall,
                  semanticsLabel: pin.quote.isEmpty
                      ? 'pinned page'
                      : 'pinned passage: ${pin.quote}',
                ),
                Text('p. ${pin.page}', style: context.text.meta),
              ],
            ),
          ),
        ),
      ),
      PaperMenu(
        label: 'Pin actions',
        icon: Icons.more_horiz,
        entries: [
          (
            'Ask about this',
            () => _leave((_) async {
              await paper.goToPage(pin.page);
              paper.chat.about(
                Attached(
                  page: pin.page,
                  text: pin.quote,
                  rects: pin.rects,
                  pinId: pin.pinId,
                ),
              );
            }),
          ),
          (
            'Add note',
            () => _leave(
              (context) => showPaperNote(
                context,
                paper,
                page: pin.page,
                quote: pin.quote,
              ),
            ),
          ),
          ('Remove pin', () => paper.removePin(pin.pinId)),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.surface,
    child: SafeArea(
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: 'Contents',
        child: ListenableBuilder(
          listenable: Listenable.merge([paper, paper.app]),
          builder: (context, _) {
            final view = paper.view;
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('Contents', style: context.text.heading),
                      ),
                      AppIconButton(
                        Icons.close,
                        label: 'Close',
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  if (paper.picture) ...[
                    _heading('Marks'),
                    if (paper.marks.isEmpty)
                      _empty('Choose Mark to keep a part of the picture here.'),
                    for (final (i, mark) in paper.marks.indexed)
                      _mark(i + 1, mark),
                  ] else ...[
                    _heading('Sections'),
                    if (view.sections.isEmpty)
                      _empty(
                        'This PDF has no outline. Use the page numbers, or pin '
                        'the places you want to return to.',
                      ),
                    for (final section in view.sections) _section(section),
                    _heading('Pinned'),
                    if (view.pins.isEmpty)
                      _empty(
                        'Select a passage and choose Pin to keep it here.',
                      ),
                    for (final pin in view.pins) _pin(pin),
                  ],
                  Loader<List<NoteView>>(
                    id: 'notes:${paper.paperId}',
                    version: paper.app.version,
                    load: () =>
                        paper.app.studio.paperNotes(paperId: paper.paperId),
                    builder: (context, notes) {
                      final kept = [
                        for (final n in notes)
                          if (!paper.app.deletingNotes.contains(n.noteId)) n,
                      ];
                      if (kept.isEmpty) return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _heading('Notes'),
                          for (final note in kept) _note(note),
                        ],
                      );
                    },
                  ),
                  KeyedSubtree(key: _details, child: _heading('Details')),
                  PaperDetails(
                    view: view,
                    onRemovePdf: () async {
                      if (!await confirmRemovePdf(context, view)) return;
                      if (context.mounted) Navigator.pop(context);
                      await paper.removePdf();
                    },
                    onRemovePaper: _remove,
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: AppButton(
                      "Clear this paper's conversation",
                      kind: ButtonKind.outlined,
                      onPressed: _clear,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ),
  );
}
