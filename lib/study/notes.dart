import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import 'study_controller.dart';

class NoteCard extends StatelessWidget {
  const NoteCard({super.key, required this.study, required this.note});
  final StudyController study;
  final NoteView note;

  @override
  Widget build(BuildContext context) => OwnBlock(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (note.title.isNotEmpty) Text(note.title, style: context.text.button),
        MarkdownView(note.bodyMd, style: context.text.bodySmall),
        Align(
          alignment: Alignment.centerRight,
          child: AppButton(
            'Edit',
            semanticLabel: 'Edit note ${note.title}',
            kind: ButtonKind.mark,
            onPressed: () => study.openNote(note),
          ),
        ),
      ],
    ),
  );
}

class NoteEditorOverlay extends StatefulWidget {
  const NoteEditorOverlay({super.key, required this.study});
  final StudyController study;

  @override
  State<NoteEditorOverlay> createState() => _NoteEditorOverlayState();
}

class _NoteEditorOverlayState extends State<NoteEditorOverlay> {
  late final _title = TextEditingController(
    text: widget.study.editingNote?.title ?? '',
  );
  late final _body = TextEditingController(
    text: widget.study.editingNote?.bodyMd ?? '',
  );

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _save() {
    if (_body.text.trim().isEmpty) return;
    widget.study.saveNote(_title.text.trim(), _body.text);
  }

  @override
  Widget build(BuildContext context) {
    final study = widget.study;
    final c = context.colors;
    final layout = context.layout;
    final note = study.editingNote;
    final panel = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _save,
      },
      child: Material(
        color: c.surface,
        shape: Border.all(color: c.rule),
        child: SafeArea(
          left: false,
          top: !layout.compact,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        note == null ? 'Add note' : 'Edit note',
                        style: context.text.button,
                      ),
                    ),
                    AppIconButton(
                      Icons.close,
                      label: 'Close note',
                      onPressed: study.closeNote,
                    ),
                  ],
                ),
                TextField(
                  controller: _title,
                  maxLength: 200,
                  style: context.text.label,
                  decoration: const InputDecoration(
                    hintText: 'Title (optional)',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _body,
                  autofocus: true,
                  minLines: 4,
                  maxLines: 10,
                  maxLength: 24000,
                  style: context.text.bodySmall,
                  decoration: const InputDecoration(
                    hintText: 'Your note',
                    counterText: '',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    AppButton(
                      'Save',
                      kind: ButtonKind.mark,
                      onPressed: _body.text.trim().isEmpty ? null : _save,
                    ),
                    if (note != null)
                      AppButton(
                        'Delete',
                        kind: ButtonKind.danger,
                        onPressed: () => study.deleteNote(note),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return FocusScope(
      autofocus: true,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: study.closeNote,
              excludeFromSemantics: true,
              child: const ColoredBox(color: Color(0x66000000)),
            ),
          ),
          if (layout.compact)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: layout.size.height * .75,
                ),
                child: panel,
              ),
            )
          else
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: 320 + MediaQuery.paddingOf(context).right,
              child: panel,
            ),
        ],
      ),
    );
  }
}
