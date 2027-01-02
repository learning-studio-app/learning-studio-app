/// The marks of a picture: each region that has a pin, a note or both (R32.3).
library;

import '../material/picture_geometry.dart';
import '../src/rust/api/types.dart';

class Mark {
  Mark(this.rect, {this.pin, this.note});

  /// In fractions of the stored picture.
  final PageRect rect;
  PaperPin? pin;
  NoteView? note;

  String get id => pin?.pinId ?? note!.noteId;
}

bool _same(PageRect a, PageRect b) =>
    (a.left - b.left).abs() < .002 &&
    (a.top - b.top).abs() < .002 &&
    (a.width - b.width).abs() < .002 &&
    (a.height - b.height).abs() < .002;

/// In reading order, as the picture stands: the first is mark 1.
List<Mark> picturedMarks(List<PaperPin> pins, List<NoteView> notes) {
  final marks = <Mark>[];
  Mark at(PageRect rect) =>
      marks.where((m) => _same(m.rect, rect)).firstOrNull ??
      (marks..add(Mark(rect))).last;
  // Oldest first, so that a pin made twice keeps its first.
  for (final pin in pins.reversed) {
    if (pin.rects.isNotEmpty) at(pin.rects.first).pin ??= pin;
  }
  for (final note in notes) {
    if (note.area case final area?) at(area).note ??= note;
  }
  return [
    for (final i in readingOrder([for (final m in marks) m.rect])) marks[i],
  ];
}

/// The number of the mark that holds the note [noteId], or stands on [area]; 0
/// for neither.
int markNumber(List<Mark> marks, {String? noteId, PageRect? area}) =>
    marks.indexWhere(
      (m) =>
          (noteId != null && m.note?.noteId == noteId) ||
          (area != null && _same(m.rect, area)),
    ) +
    1;
