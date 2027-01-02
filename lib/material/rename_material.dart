/// Calling a picture something else.
library;

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';

Future<void> renameMaterial(AppController app, String paperId, String title) =>
    app.mutate(
      () => app.studio.renamePaper(paperId: paperId, title: title),
      "That couldn't be renamed.",
    );

/// **Rename**: asks for the new name. Says whether one was given.
Future<bool> askRename(
  BuildContext context,
  AppController app,
  PaperSummary paper,
) async {
  final title = await showDialog<String>(
    context: context,
    barrierColor: const Color(0x66000000),
    builder: (_) => _Rename(paper.title),
  );
  if (title == null || title.isEmpty || title == paper.title) return false;
  await renameMaterial(app, paper.paperId, title);
  return true;
}

class _Rename extends StatefulWidget {
  const _Rename(this.title);
  final String title;

  @override
  State<_Rename> createState() => _RenameState();
}

class _RenameState extends State<_Rename> {
  // Selected, so that typing replaces it.
  late final _name = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.title,
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: widget.title.length,
      ),
    ),
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(context, _name.text.trim());

  @override
  Widget build(BuildContext context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              style: context.text.body,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                AppButton('Save', kind: ButtonKind.filled, onPressed: _save),
                AppButton('Cancel', onPressed: () => Navigator.pop(context)),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
