/// Where a lesson note leads, and what a note whose place a course update took
/// away still offers (R30.11).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';

const placeNotFound = 'Place not found';

/// What to call a note in a list: its title, else how its text begins.
String noteName(NoteView note) {
  if (note.title.isNotEmpty) return note.title;
  final line = note.bodyMd
      .split('\n')
      .map((l) => l.replaceFirst(RegExp(r'^[#>*\-\s]+'), '').trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => 'Note')
      .characters;
  return line.length > 60 ? '${line.take(60)}\u2026' : line.string;
}

/// A note's step, or the lesson's Notes when the step can't be found.
void openNotePlace(AppController app, String lectureId, String? segmentId) {
  if (segmentId == null) {
    app.push(Screen.lecture, lectureId);
  } else {
    unawaited(app.openStudy(lectureId, segmentId: segmentId));
  }
}

/// **Place not found** under such a note in the lesson's Notes, with **Edit**:
/// it is on no step, so it can be changed only here.
class LostNoteActions extends StatelessWidget {
  const LostNoteActions({
    super.key,
    required this.note,
    required this.segmentId,
  });
  final NoteView note;

  /// Any step of the lesson: saving a change leaves the note where it was.
  final String segmentId;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(
        placeNotFound,
        style: context.text.small.copyWith(color: context.colors.ink2),
      ),
      AppButton(
        'Edit',
        semanticLabel: 'Edit note ${noteName(note)}',
        kind: ButtonKind.mark,
        onPressed: () => showDialog<void>(
          context: context,
          builder: (context) => _Editor(note: note, segmentId: segmentId),
        ),
      ),
    ],
  );
}

class _Editor extends StatefulWidget {
  const _Editor({required this.note, required this.segmentId});
  final NoteView note;
  final String segmentId;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final _title = TextEditingController(text: widget.note.title);
  late final _body = TextEditingController(text: widget.note.bodyMd);

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _change(Future<void> Function() action) async {
    final app = AppScope.of(context);
    final navigator = Navigator.of(context);
    if (await app.mutate(action, 'Your note could not be saved.')) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final seriesId = app.seriesId!;
    return AlertDialog(
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          children: [
            TextField(
              controller: _title,
              style: context.text.label,
              decoration: const InputDecoration(labelText: 'Title (optional)'),
            ),
            TextField(
              controller: _body,
              style: context.text.label,
              minLines: 4,
              maxLines: 10,
              decoration: const InputDecoration(labelText: 'Note'),
            ),
          ],
        ),
      ),
      actions: [
        AppButton(
          'Delete',
          kind: ButtonKind.danger,
          onPressed: () {
            final noteId = widget.note.noteId;
            Navigator.of(context).pop();
            app.deleteNoteWithUndo(
              noteId,
              () => app.mutate(
                () => app.studio.deleteNote(seriesId: seriesId, noteId: noteId),
                'Your note could not be saved.',
              ),
            );
          },
        ),
        AppButton('Cancel', onPressed: () => Navigator.of(context).pop()),
        AppButton(
          'Save',
          kind: ButtonKind.filled,
          onPressed: () {
            if (_body.text.trim().isEmpty) return;
            _change(
              () => app.studio.saveNote(
                seriesId: seriesId,
                lectureId: widget.note.lectureId!,
                segmentId: widget.segmentId,
                noteId: widget.note.noteId,
                title: _title.text,
                bodyMd: _body.text,
              ),
            );
          },
        ),
      ],
    );
  }
}
