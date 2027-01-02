import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import 'study_controller.dart';
import '../widgets/markdown/maths.dart';

class NoteCard extends StatelessWidget {
  const NoteCard({super.key, required this.study, required this.note});
  final StudyController study;
  final NoteView note;

  @override
  Widget build(BuildContext context) => OwnBlock(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (note.title.isNotEmpty)
          Text(plainLabel(context, note.title), style: context.text.button),
        MarkdownView(note.bodyMd, style: context.text.bodySmall),
        Align(
          alignment: Alignment.centerRight,
          child: AppButton(
            'Edit',
            semanticLabel: plainLabel(context, 'Edit note ${note.title}'),
            kind: ButtonKind.mark,
            onPressed: () => study.openNote(note),
          ),
        ),
      ],
    ),
  );
}

class NoteEditorOverlay extends StatelessWidget {
  const NoteEditorOverlay({super.key, required this.study});
  final StudyController study;

  @override
  Widget build(BuildContext context) {
    final note = study.editingNote;
    return NoteEditor(
      note: note,
      onSave: study.saveNote,
      onDelete: note == null ? null : () => study.deleteNote(note),
      onClose: study.closeNote,
    );
  }
}

/// The note editor over a lesson or a paper: a side sheet, or a bottom sheet
/// on a phone.
class NoteEditor extends StatefulWidget {
  const NoteEditor({
    super.key,
    required this.note,
    this.about,
    required this.onSave,
    required this.onDelete,
    required this.onClose,
    this.onGoTo,
    this.reading = false,
  });

  /// The note is shown first, its maths typeset, with **Edit** to change it.
  final bool reading;

  /// For a note on a paper: shows the place, with the words as they are.
  final void Function(String title, String body)? onGoTo;

  /// The note being changed; null for a new one.
  final NoteView? note;

  /// What the note is on, over its words.
  final Widget? about;
  final void Function(String title, String body) onSave;
  final VoidCallback? onDelete;
  final VoidCallback onClose;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final _title = TextEditingController(text: widget.note?.title ?? '');
  late final _body = TextEditingController(text: widget.note?.bodyMd ?? '');
  late bool _reading = widget.reading && widget.note != null;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _save() {
    if (_body.text.trim().isEmpty) return;
    widget.onSave(_title.text.trim(), _body.text);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final layout = context.layout;
    final note = widget.note;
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
                        note == null
                            ? 'Add note'
                            : _reading
                            ? 'Note'
                            : 'Edit note',
                        style: context.text.button,
                      ),
                    ),
                    AppIconButton(
                      Icons.close,
                      label: 'Close note',
                      onPressed: widget.onClose,
                    ),
                  ],
                ),
                ?widget.about,
                if (_reading) ...[
                  if (_title.text.isNotEmpty)
                    Text(
                      plainLabel(context, _title.text),
                      style: context.text.button,
                    ),
                  MarkdownView(_body.text, style: context.text.bodySmall),
                ] else ...[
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
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    if (_reading)
                      AppButton(
                        'Edit',
                        kind: ButtonKind.mark,
                        autofocus: true,
                        onPressed: () => setState(() => _reading = false),
                      )
                    else
                      AppButton(
                        'Save',
                        kind: ButtonKind.mark,
                        onPressed: _body.text.trim().isEmpty ? null : _save,
                      ),
                    if (widget.onGoTo case final go?)
                      AppButton(
                        'Go to page',
                        kind: ButtonKind.outlined,
                        onPressed: () => go(_title.text.trim(), _body.text),
                      ),
                    if (widget.onDelete != null)
                      AppButton(
                        'Delete',
                        kind: ButtonKind.danger,
                        onPressed: widget.onDelete,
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
              onTap: widget.onClose,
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
