import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';

Future<void> exportData(AppController app) async {
  try {
    final done = await app.services.files.export(
      (path) => app.studio.exportData(path: path),
    );
    if (done) app.toast('Data exported.');
  } catch (_) {
    app.toast('The export did not finish.');
  }
}

Future<bool> importData(BuildContext context, AppController app) async {
  final path = await app.services.files.pickImport();
  if (path == null || !context.mounted) return false;
  final yes = await confirm(
    context,
    message:
        'Replace your progress, questions, conversations and notes with this '
        'file? The current data is kept aside.',
    action: 'Import',
  );
  if (!yes) return false;
  try {
    await app.studio.importData(path: path);
  } on StudioError catch (_) {
    app.toast('That file could not be imported. Nothing changed.');
    return false;
  }
  app.study?.dispose();
  app.study = null;
  await app.refresh();
  app.toast('Data imported.');
  return true;
}
