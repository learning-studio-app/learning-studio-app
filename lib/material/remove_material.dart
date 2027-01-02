/// **Delete the material**: asks first, listing the notes that go with it.
library;

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../knowledge/note_places.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../sync/files_widgets.dart';

Future<bool> deleteMaterial(
  BuildContext context,
  AppController app,
  PaperSummary paper,
) async {
  final List<NoteView> notes;
  final int pins;
  try {
    notes = await app.studio.paperNotes(paperId: paper.paperId);
    pins = (await app.studio.paper(paperId: paper.paperId)).pins.length;
  } on StudioError catch (e) {
    app.handle(e);
    return false;
  }
  if (!context.mounted) return false;
  final gone = [
    'the file',
    if (pins > 0)
      plural(pins, paper.kind == MaterialKind.image ? 'mark' : 'pin'),
    if (notes.isNotEmpty) plural(notes.length, 'note'),
    'its conversation',
  ];
  final names = [for (final n in notes) '• ${noteName(n)}'];
  final yes = await confirm(
    context,
    message: [
      'Delete ${paper.title}? This removes ${gone.take(gone.length - 1).join(', ')} '
          'and ${gone.last} ${removedFrom(app)}.',
      if (names.isNotEmpty) names.join('\n'),
      ?keptByGitHubLine(app),
    ].join('\n\n'),
    action: 'Delete',
  );
  if (!yes) return false;
  return app.delete(
    paper.paperId,
    () => app.studio.deleteMaterial(paperId: paper.paperId),
    'The material could not be deleted.',
  );
}
