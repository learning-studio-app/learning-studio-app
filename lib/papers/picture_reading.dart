/// A picture of the learner's, in the reader: zoom, mark, note, turn and ask
/// (UX §7.12).
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../app/layout.dart';
import '../material/material_copy.dart';
import '../material/picture_viewer.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../lesson/teacher_panel.dart' show PanelPlace;
import 'missing_file.dart';
import 'paper_chat.dart';
import 'paper_controller.dart';
import 'paper_notes.dart';
import 'panel_place.dart';
import 'picture_marks.dart';

class PictureReading extends StatefulWidget {
  const PictureReading({super.key, required this.paper});
  final PaperController paper;

  @override
  State<PictureReading> createState() => _PictureReadingState();
}

class _PictureReadingState extends State<PictureReading> {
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

  /// The room the half sheet covers at the foot of the picture, which is kept
  /// above it so that what is asked about stays in sight.
  double _covered(BuildContext context, double room) {
    final layout = context.layout;
    if (paperPanelPlace(layout) != PanelPlace.bottom ||
        !paper.chat.askOpen ||
        paper.chat.full) {
      return 0;
    }
    // The message bar and the system's inset are under the picture already.
    final under = 64 + context.bottomInset;
    final sheet = halfSheet(layout, layout.size.height) - under;
    return sheet.clamp(0, math.max(0, room - 120)).toDouble();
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

  List<MarkAction> _actions(PictureMark shown) {
    final mark = paper.marks.where((m) => m.id == shown.id).firstOrNull;
    if (mark == null) return const [];
    return [
      ('Ask about this', () => _ask(paper, mark)),
      if (mark.note == null)
        ('Add a note', () => _note(context, paper, mark))
      else
        ('Open note', () => _note(context, paper, mark)),
      ('Remove', () => paper.removeMark(mark)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([paper, paper.app, paper.chat]),
      builder: (context, _) {
        final marks = paper.marks;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!toolsInTopBar(paper, context.layout))
              Container(
                decoration: BoxDecoration(
                  color: context.colors.surface,
                  border: Border(
                    bottom: BorderSide(color: context.colors.rule),
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Wrap(
                  spacing: 4,
                  children: pictureTools(
                    context,
                    paper,
                    icons: !context.layout.compact,
                  ),
                ),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, room) => Padding(
                  padding: EdgeInsets.only(
                    bottom: _covered(context, room.maxHeight),
                  ),
                  child: Loader<Uint8List?>(
                    id: '${paper.paperId}:${paper.file}',
                    version: 0,
                    load: _bytes,
                    builder: (context, bytes) => bytes == null
                        ? MissingFile(paper: paper)
                        : PictureViewer(
                            key: paper.picturePane,
                            bytes: bytes,
                            turns: paper.turns,
                            description:
                                '${paper.summary.title}, added '
                                '${date(paper.summary.updatedAt)}, '
                                '${plural(marks.length, 'mark')}',
                            marks: [
                              for (final m in marks)
                                PictureMark(
                                  id: m.id,
                                  number: paper.numberOf(m),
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
                              if (mark != null) _note(context, paper, mark);
                            },
                          ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The note on [mark], or on the whole picture.
void _note(
  BuildContext context,
  PaperController paper,
  Mark? mark, {
  bool edit = false,
}) {
  showPaperNote(
    context,
    paper,
    note: mark?.note,
    page: 1,
    area: mark?.rect,
    edit: edit,
  );
}

void _ask(PaperController paper, Mark mark) {
  final number = paper.numberOf(mark);
  final typed = mark.note?.bodyMd.trim() ?? '';
  paper.chat.about(
    Attached(
      page: 1,
      text: typed,
      pinId: mark.pin?.pinId,
      label: 'the part you marked, $number',
      typed: typed.isNotEmpty,
      markId: mark.id,
    ),
  );
}

/// **Mark**, **Note**, **Turn** and **Ask**: a bar of their own, or on a phone
/// part of the reader's one bar, without their signs.
List<Widget> pictureTools(
  BuildContext context,
  PaperController paper, {
  bool icons = true,
}) {
  Mark? inHand() =>
      paper.marks.where((m) => m.id == paper.selectedMark).firstOrNull;
  return [
    AppButton(
      'Mark',
      icon: icons ? Icons.crop_free : null,
      onPressed: () {
        final viewer = paper.picturePane.currentState as PictureViewerState?;
        // Without a pointer to drag with, the region starts in the middle.
        MediaQuery.accessibleNavigationOf(context)
            ? viewer?.startMark()
            : viewer?.toggleMarking();
      },
    ),
    AppButton(
      'Note',
      icon: icons ? Icons.sticky_note_2_outlined : null,
      onPressed: () => _note(context, paper, inHand()),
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
        final mark = inHand();
        mark == null ? paper.chat.openAsk() : _ask(paper, mark);
      },
    ),
  ];
}

/// A phone keeps a picture's tools in the reader's one bar, unless the text is
/// too large for them to fit.
bool toolsInTopBar(PaperController paper, LayoutInfo layout) =>
    paper.picture && layout.compact && !layout.largeText;
