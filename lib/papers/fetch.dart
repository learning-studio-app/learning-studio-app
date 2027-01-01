import 'package:flutter/foundation.dart';

import '../src/rust/api/studio.dart';
import '../src/rust/api/types.dart';

typedef PaperAdded = ({
  String paperId,
  bool alreadySaved,
  PaperProblem? pdfProblem,
});

/// One add, download or attach: what it is doing and how it ended.
class PaperFetch extends ChangeNotifier {
  PaperFetch(this.studio);
  final Studio studio;

  static int _ids = 0;

  PaperInput? input;
  bool busy = false;

  /// Bytes so far and, when the server said, in all.
  int? received, total;

  /// Why nothing was added.
  PaperProblem? problem;

  /// The paper, once saved, and why it has no PDF.
  PaperAdded? added;

  String? _id;
  bool _disposed = false;

  Future<PaperAdded?> run(PaperInput next) async {
    if (busy) return null;
    final id = _id = 'add-${++_ids}';
    input = next;
    busy = true;
    received = total = null;
    problem = null;
    added = null;
    _notify();
    try {
      await for (final event in studio.addPaper(addId: id, input: next)) {
        if (id != _id) return null;
        switch (event) {
          case PaperAddEvent_Details():
            break;
          case PaperAddEvent_Downloading(:final received, :final total):
            this.received = received;
            this.total = total;
          case PaperAddEvent_Done(
            :final paperId,
            :final alreadySaved,
            :final pdfProblem,
          ):
            added = (
              paperId: paperId,
              alreadySaved: alreadySaved,
              pdfProblem: pdfProblem,
            );
          case PaperAddEvent_Failed(problem: final failed):
            if (failed.kind != PaperProblemKind.cancelled) problem = failed;
        }
        _notify();
      }
    } on StudioError {
      problem = const PaperProblem(kind: PaperProblemKind.storage);
    }
    if (id != _id) return null;
    busy = false;
    _notify();
    return added;
  }

  void cancel() {
    final id = _id;
    if (!busy || id == null) return;
    _id = null;
    busy = false;
    studio.cancelPaperAdd(addId: id);
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    super.dispose();
  }
}
