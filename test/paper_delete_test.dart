// Deleting a paper that was opened since launch: the reader that is kept asks
// nothing more about it.
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/src/rust/api/types.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'papers_helpers.dart';

/// The core refuses every question about a paper once it is deleted.
class _Deleted extends FakeStudio {
  final gone = <String>{};
  final late_ = <String>[];

  void _check(String what, String id) {
    if (!gone.contains(id)) return;
    late_.add(what);
    throw const StudioError(kind: ErrorKind.notFound, message: 'no paper');
  }

  @override
  Future<void> deletePaper({required String paperId}) async {
    gone.add(paperId);
    await super.deletePaper(paperId: paperId);
  }

  @override
  Future<PaperView> paper({required String paperId}) async {
    _check('paper', paperId);
    return super.paper(paperId: paperId);
  }

  @override
  Future<List<NoteView>> paperNotes({required String paperId}) async {
    _check('notes', paperId);
    return super.paperNotes(paperId: paperId);
  }

  @override
  Future<PaperBrief> paperBrief({
    required String paperId,
    bool? hasText,
  }) async {
    _check('brief', paperId);
    return super.paperBrief(paperId: paperId, hasText: hasText);
  }

  @override
  Future<ThreadPage> paperThread({
    required String paperId,
    String? before,
  }) async {
    _check('thread', paperId);
    return super.paperThread(paperId: paperId, before: before);
  }

  @override
  Future<void> savePaperPosition({
    required String paperId,
    required int page,
    required int totalPages,
    double? zoom,
  }) async {
    _check('position', paperId);
    await super.savePaperPosition(
      paperId: paperId,
      page: page,
      totalPages: totalPages,
      zoom: zoom,
    );
  }
}

void main() {
  setUpAll(startPdfium);

  testWidgets('no late call on a deleted paper, and no toast', (tester) async {
    final studio = _Deleted()..addTestPaper();
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.read();
    await h.leave();
    h.app.push(Screen.library);
    await h.settle();

    final menu = find.bySemanticsLabel('Actions for Attention Is All You Need');
    await tester.ensureVisible(menu);
    await h.settle();
    await tester.tap(menu);
    await h.settle();
    await h.tap('Remove paper');
    await tester.tap(find.text('Remove paper').last);
    await h.settle();
    await tester.pump(const Duration(seconds: 2));

    expect(studio.paperRecords, isEmpty);
    expect(studio.late_, isEmpty);
    expect(find.textContaining('That did not work'), findsNothing);
  });
}
