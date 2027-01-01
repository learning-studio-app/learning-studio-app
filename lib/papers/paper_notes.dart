/// Notes on a passage of a paper (R29.3): the lesson's note editor, writing to
/// the paper's notes.
library;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/notes.dart';
import 'paper_controller.dart';

const _unsaved = 'Your note could not be saved.';

/// Opens the editor: on [note], or for a new one on [quote] of [page].
Future<void> showPaperNote(
  BuildContext context,
  PaperController paper, {
  NoteView? note,
  int? page,
  String? quote,
}) {
  final app = paper.app;
  final at = note?.page ?? page ?? paper.page;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close note',
    barrierColor: Colors.transparent,
    transitionDuration: context.layout.motion(200),
    pageBuilder: (context, _, _) {
      final navigator = Navigator.of(context);
      return Material(
        type: MaterialType.transparency,
        child: Padding(
          // Above the keyboard: a dialog is not resized for it.
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: NoteEditor(
            note: note,
            about: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                quote == null || quote.isEmpty ? 'p. $at' : '❝ p. $at · $quote',
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: context.text.small.copyWith(color: context.colors.ink2),
              ),
            ),
            onClose: navigator.pop,
            onSave: (title, body) async {
              final saved = await app.mutate(
                () => app.studio.savePaperNote(
                  paperId: paper.paperId,
                  noteId: note?.noteId,
                  title: title,
                  bodyMd: body,
                  page: at,
                  quote: quote,
                  section: paper.sectionAt(at),
                ),
                _unsaved,
              );
              if (saved && context.mounted) navigator.pop();
            },
            onDelete: note == null
                ? null
                : () {
                    navigator.pop();
                    deletePaperNote(paper, note);
                  },
          ),
        ),
      );
    },
  );
}

/// Deletes [note], with **Undo** for a few seconds.
void deletePaperNote(PaperController paper, NoteView note) {
  final app = paper.app;
  app.deleteNoteWithUndo(
    note.noteId,
    () => app.mutate(
      () => app.studio.deletePaperNote(
        paperId: paper.paperId,
        noteId: note.noteId,
      ),
      _unsaved,
    ),
  );
}
