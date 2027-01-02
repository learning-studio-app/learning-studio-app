/// A picture of the learner's, in the reader: zoom, mark, note, turn and ask
/// (UX §7.12).
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../material/material_copy.dart';
import '../material/picture_viewer.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import 'paper_chat.dart';
import 'paper_controller.dart';
import 'paper_notes.dart';
import 'picture_marks.dart';

class PictureReading extends StatefulWidget {
  const PictureReading({super.key, required this.paper});
  final PaperController paper;

  @override
  State<PictureReading> createState() => _PictureReadingState();
}

class _PictureReadingState extends State<PictureReading> {
  final _viewer = GlobalKey<PictureViewerState>();
  bool _said = false;

  PaperController get paper => widget.paper;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_said && MediaQuery.accessibleNavigationOf(context)) {
      _said = true;
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          noTextLine,
          Directionality.of(context),
        ),
      );
    }
  }

  Future<Uint8List?> _bytes() async {
    final path = paper.view.imagePath;
    if (path == null) return null;
    try {
      return await File(path).readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  Mark? get _inHand =>
      paper.marks.where((m) => m.id == paper.selectedMark).firstOrNull;

  /// The note on [mark], or on the whole picture.
  void _note(Mark? mark, {bool edit = false}) {
    showPaperNote(
      context,
      paper,
      note: mark?.note,
      page: 1,
      area: mark?.rect,
      edit: edit,
    );
  }

  void _ask(Mark mark) {
    final number = paper.marks.indexWhere((m) => m.id == mark.id) + 1;
    final typed = mark.note?.bodyMd.trim() ?? '';
    paper.chat.about(
      Attached(
        page: 1,
        text: typed,
        pinId: mark.pin?.pinId,
        label: 'the part you marked, $number',
        typed: typed.isNotEmpty,
      ),
    );
  }

  List<MarkAction> _actions(PictureMark shown) {
    final mark = paper.marks.where((m) => m.id == shown.id).firstOrNull;
    if (mark == null) return const [];
    return [
      ('Ask about this', () => _ask(mark)),
      if (mark.note == null)
        ('Add a note', () => _note(mark))
      else
        ('Open note', () => _note(mark)),
      ('Remove', () => paper.removeMark(mark)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([paper, paper.app]),
      builder: (context, _) {
        final marks = paper.marks;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _tools(context),
            Expanded(
              child: Loader<Uint8List?>(
                id: '${paper.paperId}:${paper.file}',
                version: 0,
                load: _bytes,
                builder: (context, bytes) => bytes == null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'The picture is not on this device.',
                            style: context.text.body,
                          ),
                        ),
                      )
                    : PictureViewer(
                        key: _viewer,
                        bytes: bytes,
                        description:
                            '${paper.summary.title}, added '
                            '${date(paper.summary.updatedAt)}, '
                            '${plural(marks.length, 'mark')}',
                        marks: [
                          for (final m in marks)
                            PictureMark(
                              id: m.id,
                              rect: m.rect,
                              note: m.note?.bodyMd.split('\n').first,
                            ),
                        ],
                        selected: paper.selectedMark,
                        onSelect: paper.selectMark,
                        onNewMark: paper.addMark,
                        actions: _actions,
                        onNoteTap: (shown) {
                          final mark = marks
                              .where((m) => m.id == shown.id)
                              .firstOrNull;
                          if (mark != null) _note(mark);
                        },
                      ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// On a phone the four words keep to one row, without their signs.
  Widget _tools(BuildContext context) =>
      _toolbar(context, icons: !context.layout.compact);

  Widget _toolbar(BuildContext context, {required bool icons}) => Container(
    decoration: BoxDecoration(
      color: context.colors.surface,
      border: Border(bottom: BorderSide(color: context.colors.rule)),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Wrap(
      spacing: 4,
      children: [
        AppButton(
          'Mark',
          icon: icons ? Icons.crop_free : null,
          onPressed: () {
            final viewer = _viewer.currentState;
            // Without a pointer to drag with, the region starts in the middle.
            MediaQuery.accessibleNavigationOf(context)
                ? viewer?.startMark()
                : viewer?.toggleMarking();
          },
        ),
        AppButton(
          'Note',
          icon: icons ? Icons.sticky_note_2_outlined : null,
          onPressed: () => _note(_inHand),
        ),
        AppButton(
          'Turn',
          icon: icons ? Icons.rotate_90_degrees_cw_outlined : null,
          onPressed: paper.turnPicture,
        ),
        AppButton(
          'Ask',
          icon: icons ? Icons.chat_bubble_outline : null,
          onPressed: () {
            final mark = _inHand;
            mark == null ? paper.chat.openAsk() : _ask(mark);
          },
        ),
      ],
    ),
  );
}
