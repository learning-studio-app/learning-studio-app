/// Notes on a passage of a paper (R29.3): the lesson's note editor, writing to
/// the paper's notes.
library;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/notes.dart';
import 'paper_controller.dart';
import 'picture_marks.dart';

const _unsaved = 'Your note could not be saved.';

/// Opens the editor: on [note], or for a new one on [quote] of [page].
Future<void> showPaperNote(
  BuildContext context,
  PaperController paper, {
  NoteView? note,
  int? page,
  String? quote,

  /// The part of a picture a new note is on.
  PageRect? area,

  /// Straight to the fields, as asked for by **Edit**.
  bool edit = false,
}) {
  final app = paper.app;
  final at = note?.page ?? page ?? paper.page;
  final words = note == null ? quote : note.quote;
  if (note == null) paper.chat.dropSelected();
  // Which mark of a picture this is on, if any.
  final part = paper.picture
      ? markNumber(paper.marks, noteId: note?.noteId, area: note?.area ?? area)
      : 0;
  Future<bool> save(String title, String body) => app.mutate(() async {
    await app.studio.savePaperNote(
      paperId: paper.paperId,
      noteId: note?.noteId,
      title: title,
      bodyMd: body,
      page: at,
      quote: words,
      section: paper.sectionAt(at),
      area: note == null ? area : null,
    );
  }, _unsaved);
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
            reading: !edit,
            about: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                paper.picture
                    ? part > 0
                          ? note == null
                                ? 'Mark $part. Type what it says, or what you '
                                      'make of it.'
                                : 'Mark $part'
                          : 'On the whole picture'
                    : words == null || words.isEmpty
                    ? 'p. $at'
                    : '❝ p. $at · $words',
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: context.text.small.copyWith(color: context.colors.ink2),
              ),
            ),
            onClose: navigator.pop,
            onSave: (title, body) async {
              if (await save(title, body) && context.mounted) navigator.pop();
            },
            // Changed words are kept before the page is shown.
            onGoTo: note == null || paper.picture
                ? null
                : (title, body) async {
                    final changed = title != note.title || body != note.bodyMd;
                    if (changed && body.trim().isNotEmpty) {
                      if (!await save(title, body)) return;
                    }
                    if (!context.mounted) return;
                    navigator.pop();
                    paper.goToPage(at);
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
