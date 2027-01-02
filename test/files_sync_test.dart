// PDFs and pictures in step (R32.10, UX §7.12 "Files in step"): what the screens
// say and ask, over a fake core that moves nothing.
import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/app/connection.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/sync/files_copy.dart';
import 'package:learning_studio/sync/sync_controller.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_services.dart';
import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'papers_helpers.dart';

const _repo = 'learner/my-learning';
const _id = 'arxiv-1706.03762';

class _Studio extends FakeStudio {
  _Studio() {
    syncState = const SyncStatus(
      repository: _repo,
      includeConversations: true,
      syncing: false,
    );
  }

  /// Held while files are to look as if they were moving.
  Completer<void>? hold;

  @override
  Future<SyncResult> syncFilesNow({
    required String token,
    required bool getNow,
  }) async {
    final result = await super.syncFilesNow(token: token, getNow: getNow);
    await hold?.future;
    return result;
  }
}

SyncFiles _files({
  bool keep = true,
  bool mobile = false,
  bool onMobile = false,
  FilesQuestion? question,
  FileState? state,
  int toDownload = 0,
  int toUpload = 0,
  int stored = 0,
  bool full = false,
  bool large = false,
}) => SyncFiles(
  keepFiles: keep,
  useMobileData: mobile,
  onMobileData: onMobile,
  question: question,
  papers: [
    if (state != null)
      PaperFileState(
        paperId: _id,
        title: 'Attention Is All You Need',
        state: state,
        bytes: 12000000,
      ),
  ],
  toDownloadFiles: toDownload,
  toDownloadBytes: toDownload * 12000000,
  toUploadFiles: toUpload,
  toUploadBytes: toUpload * 1000000,
  storedBytes: stored,
  limitBytes: 4000000000,
  deviceBytes: 640000000,
  full: full,
  largeNotice: large,
);

const _question = FilesQuestion(
  files: 23,
  bytes: 310000000,
  tooLarge: 2,
  repository: _repo,
);

Future<Harness> _open(
  WidgetTester tester,
  _Studio studio, {
  Size size = laptop,
  Connection connection = const NoConnection(),
  double textScale = 1,
}) => pumpApp(
  tester,
  size: size,
  studio: studio,
  secureStore: FakeSecrets()..values[syncTokenName] = 'github_pat_secret',
  connection: connection,
  textScale: textScale,
);

Future<void> _syncPage(Harness h) async {
  h.app.push(Screen.settings);
  await h.settle();
  await h.tap('Where your learning is kept');
}

void main() {
  setUpAll(startPdfium);

  test('the words', () {
    expect(fileSize(4000000000), '4 GB');
    expect(fileSize(12000000), '12 MB');
    expect(
      questionLine(_question),
      '23 files, 310 MB will be uploaded to your private repository '
      '$_repo. 2 files are over 50 MB and stay on this device.',
    );
    expect(
      progressLine(
        const FilesProgress(
          upload: false,
          files: 3,
          doneBytes: 18000000,
          totalBytes: 34000000,
        ),
      ),
      'Getting 3 files · 18 of 34 MB',
    );
    expect(isMobileData([ConnectivityResult.mobile]), isTrue);
    expect(
      isMobileData([ConnectivityResult.mobile, ConnectivityResult.vpn]),
      isTrue,
    );
    expect(isMobileData([ConnectivityResult.wifi]), isFalse);
    expect(isMobileData([ConnectivityResult.none]), isFalse);
    // A phone that says only this may be on mobile data behind a VPN.
    expect(isMobileData([ConnectivityResult.other]), isTrue);
  });

  testWidgets('the connection is said first, and files follow the text', (
    tester,
  ) async {
    final studio = _Studio();
    await _open(tester, studio);
    final calls = studio.calls
        .where((c) => c.startsWith('sync'))
        .toList(growable: false);
    expect(calls, ['syncSetConnection false', 'syncNow', 'syncFilesNow']);
  });

  testWidgets('back on Wi-Fi, what waited goes', (tester) async {
    final connection = FakeConnection(mobile: true);
    final studio = _Studio()
      ..syncFilesState = _files(onMobile: true, toUpload: 2);
    final h = await _open(tester, studio, connection: connection, size: tablet);
    expect(studio.calls, contains('syncSetConnection true'));
    await _syncPage(h);
    expect(find.textContaining('2 files waiting for Wi-Fi'), findsOneWidget);
    studio.calls.clear();
    connection.become(mobileData: false);
    await h.settle();
    expect(studio.calls, [
      'syncSetConnection false',
      'syncNow',
      'syncFilesNow',
    ]);
  });

  for (final (size, handheld) in [(laptop, false), (phone, true)]) {
    testWidgets('asked once, with three answers ($size)', (tester) async {
      final studio = _Studio()..syncFilesState = _files(question: _question);
      final h = await _open(
        tester,
        studio,
        size: size,
        connection: handheld ? FakeConnection() : const NoConnection(),
        textScale: handheld ? 2 : 1,
      );
      expect(find.text('Keep your PDFs and pictures in step?'), findsOneWidget);
      // The usual answer: Wi-Fi only on a phone, Upload on a laptop.
      final usual = handheld ? 'Upload on Wi-Fi only' : 'Upload';
      expect(
        tester.getSemantics(find.text(usual)),
        matchesSemantics(
          label: usual,
          isButton: true,
          isFocusable: true,
          isFocused: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      studio.calls.clear();
      await h.tap(usual);
      expect(studio.calls, [
        'syncAnswerFiles ${handheld ? 'uploadOnWifiOnly' : 'upload'}',
        'syncFilesNow',
      ]);
      expect(find.text('Keep your PDFs and pictures in step?'), findsNothing);
    });
  }

  testWidgets('never asked inside a lesson', (tester) async {
    final studio = _Studio();
    final h = await _open(tester, studio);
    await h.study(1);
    studio.syncFilesState = _files(question: _question);
    unawaited(h.app.sync.run());
    await h.settle();
    expect(find.text('Keep your PDFs and pictures in step?'), findsNothing);
    h.app.back();
    await h.settle();
    await h.tap('Keep files on this device');
    expect(studio.calls, contains('syncAnswerFiles keepOnDevice'));
  });

  testWidgets('Settings: two switches, totals, progress and notices', (
    tester,
  ) async {
    final studio = _Studio()
      ..syncFilesState = _files(
        state: FileState.inStep,
        toDownload: 3,
        stored: 1100000000,
        full: true,
        large: true,
      );
    final h = await _open(
      tester,
      studio,
      size: tablet,
      connection: FakeConnection(),
    );
    // The notice is said once, on whichever screen comes first: Today here.
    expect(find.text(repositoryLarge), findsOneWidget);
    expect(studio.calls, contains('syncFilesNoticeSeen'));
    await _syncPage(h);
    expect(find.text('Keep PDFs and pictures in step'), findsOneWidget);
    expect(find.text('Use mobile data for files'), findsOneWidget);
    expect(find.text('1 file in step'), findsOneWidget);
    expect(find.text('Waiting: 3 to get, 36 MB'), findsOneWidget);
    expect(find.text('Files kept in step: 1.1 GB of 4 GB'), findsOneWidget);
    expect(find.text('On this device: 640 MB'), findsOneWidget);
    expect(find.textContaining('Your repository is full'), findsOneWidget);

    await h.tap('Use mobile data for files');
    expect(studio.calls, contains('syncSetFilesOnMobileData true'));

    // Get it now says how much first; while it moves, a line and no button.
    studio
      ..hold = Completer<void>()
      ..filesProgress = const FilesProgress(
        upload: false,
        files: 3,
        doneBytes: 18000000,
        totalBytes: 36000000,
      );
    await tester.ensureVisible(find.text('Get it now'));
    await tester.tap(find.text('Get it now'));
    await h.settle();
    expect(find.textContaining('all 3 files'), findsOneWidget);
    await tester.tap(find.text('Get them'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(studio.calls, contains('syncFilesNow getNow'));
    expect(find.text('Getting 3 files · 18 of 36 MB'), findsWidgets);
    expect(find.text('Get it now'), findsNothing);
    studio
      ..filesProgress = null
      ..hold!.complete();
    await h.settle();
    expect(find.textContaining('Getting 3 files'), findsNothing);

    await h.tap('Keep PDFs and pictures in step');
    expect(studio.calls, contains('syncSetKeepFiles false'));
    expect(find.text('Use mobile data for files'), findsNothing);
  });

  testWidgets('a laptop has no mobile data switch', (tester) async {
    final h = await _open(tester, _Studio());
    await _syncPage(h);
    expect(find.text('Keep PDFs and pictures in step'), findsOneWidget);
    expect(find.text('Use mobile data for files'), findsNothing);
    await h.tap('What is kept in step, and what never is');
    expect(
      find.textContaining('PDF files and pictures, up to'),
      findsOneWidget,
    );
  });

  testWidgets('a file on its way: in the Library and in the reader', (
    tester,
  ) async {
    final studio = _Studio()
      ..syncFilesState = _files(state: FileState.toDownload, toDownload: 1);
    studio.addTestPaper(withPdf: false);
    final h = await _open(tester, studio);
    h.app.go(Screen.library);
    await h.settle();
    expect(find.text('Not on this device yet · 12 MB'), findsOneWidget);
    expect(find.text('Get it now'), findsOneWidget);
    unawaited(h.app.openPaper(_id));
    await h.settle();
    expect(find.text('Not on this device yet · 12 MB'), findsOneWidget);
    studio.calls.clear();
    await h.tap('Get it now');
    expect(studio.calls, ['syncFilesNow getNow']);
  });

  testWidgets('not in the repository: Add it again takes only the same', (
    tester,
  ) async {
    final studio = _Studio()
      ..syncFilesState = _files(state: FileState.notHere)
      ..addProblem = const PaperProblem(kind: PaperProblemKind.differentFile);
    studio.addTestPaper(withPdf: false);
    final h = await _open(tester, studio);
    unawaited(h.app.openPaper(_id));
    await h.settle();
    // One of the course's own can still be downloaded, or chosen.
    expect(find.text('No PDF saved for this paper.'), findsOneWidget);

    // One of the learner's own can only be added again.
    final view = studio.paperRecords[_id]!;
    h.app.back();
    studio.paperRecords[_id] = PaperView(
      summary: PaperSummary(
        paperId: _id,
        title: view.summary.title,
        authors: const [],
        status: ReadingStatus.queued,
        currentPage: 1,
        hasPdf: false,
        pdfBytes: 0,
        updatedAt: view.summary.updatedAt,
        unreadable: false,
        yours: true,
      ),
      abstractMd: '',
      sections: const [],
      pins: const [],
      usedIn: const [],
      askedInPlugin: const [],
    );
    unawaited(h.app.openPaper(_id));
    await h.settle();
    expect(
      find.text('$notHereLine It isn\'t in your repository.'),
      findsOneWidget,
    );
    await h.tap('Add it again');
    expect(find.text(differentFileLine), findsOneWidget);
    expect(find.text('Add as new material'), findsOneWidget);
  });

  testWidgets('in step only once the files are, and the switches stay', (
    tester,
  ) async {
    final hold = Completer<void>();
    final studio = _Studio()
      ..hold = hold
      ..syncFilesState = _files(state: FileState.toUpload, toUpload: 2)
      ..filesProgress = const FilesProgress(
        upload: true,
        files: 2,
        doneBytes: 0,
        totalBytes: 2000000,
      );
    final h = await _open(tester, studio);
    // Opening the app finds an upload still going.
    await _syncPage(h);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Keep PDFs and pictures in step'), findsOneWidget);
    expect(find.textContaining('In step'), findsNothing);
    expect(find.textContaining('Sending 2 files'), findsWidgets);
    await h.tap('Sync now');
    expect(find.text('Syncs again once the files have moved.'), findsOneWidget);
    studio.filesProgress = null;
    hold.complete();
    await h.settle();
    // Sent nothing after all, by the fake's count.
    expect(find.textContaining('2 files still to send'), findsOneWidget);

    await h.tap('Keep PDFs and pictures in step');
    expect(find.textContaining('Copies already in your repository'), findsOne);
  });

  testWidgets('a file on this device alone is not called in step', (
    tester,
  ) async {
    final studio = _Studio()
      ..syncFilesState = _files(keep: false, state: FileState.deviceOnly);
    final h = await _open(tester, studio);
    await _syncPage(h);
    expect(find.textContaining('1 file only on this device'), findsOneWidget);
    expect(
      find.textContaining('Notes and progress in step · '),
      findsOneWidget,
    );
    expect(find.textContaining('In step · '), findsNothing);
  });

  testWidgets('a change not yet sent is not called in step', (tester) async {
    final studio = _Studio()..syncFilesState = _files();
    final h = await _open(tester, studio);
    await _syncPage(h);
    expect(find.textContaining('In step · '), findsOneWidget);
    // A mark or a turn since the last run: nothing runs for it until the
    // next time a sync does (R31.7).
    h.app.navigatorKey.currentState!.pop();
    await h.settle();
    studio.syncPendingState = const SyncPending(
      text: true,
      files: 0,
      question: false,
      onlyHere: 0,
      notHere: 0,
    );
    await h.tap('Where your learning is kept');
    expect(find.textContaining('Changes waiting to sync · '), findsOneWidget);
    expect(find.textContaining('In step'), findsNothing);
  });

  test('only here, or not here, with why', () {
    expect(fileStateLine(FileState.deviceOnly, 1), isNull);
    expect(
      fileStateLine(FileState.deviceOnly, 1, keeps: false),
      '$onlyHere: keeping files in step is off.',
    );
    expect(
      fileStateLine(FileState.deviceOnly, 1, asking: true),
      startsWith('$onlyHere until you choose'),
    );
    expect(
      fileStateLine(FileState.notHere, 84000000),
      endsWith('It is too large to keep in step.'),
    );
    expect(
      fileStateLine(FileState.notHere, 1, keeps: false),
      endsWith('Keeping files in step is off on this device.'),
    );
  });

  testWidgets(
    'the switch off: marked in the Library, the reader and Settings',
    (tester) async {
      final studio = _Studio()
        ..syncFilesState = _files(state: FileState.deviceOnly, keep: false);
      studio.addTestPaper();
      final h = await _open(tester, studio);
      const line = '$onlyHere: keeping files in step is off.';
      h.app.go(Screen.library);
      await h.settle();
      expect(find.text(line), findsOneWidget);
      unawaited(h.app.openPaper(_id));
      await h.settle();
      expect(find.text(line), findsOneWidget);
      h.app.back();
      await _syncPage(h);
      expect(find.text('1 file only on this device'), findsOneWidget);
    },
  );

  for (final state in [FileState.tooLarge, FileState.noRoom]) {
    testWidgets('here and staying here says why: $state', (tester) async {
      final studio = _Studio()..syncFilesState = _files(state: state);
      studio.addTestPaper();
      final h = await _open(tester, studio);
      h.app.go(Screen.library);
      await h.settle();
      expect(find.textContaining(onlyHere), findsOneWidget);
    });
  }

  testWidgets('removing says that GitHub keeps a copy', (tester) async {
    final studio = _Studio();
    studio.addTestPaper();
    final h = await _open(tester, studio);
    h.app.go(Screen.library);
    await h.settle();
    await tester.ensureVisible(find.byIcon(Icons.more_horiz));
    await h.settle();
    await tester.tap(find.byIcon(Icons.more_horiz));
    await h.settle();
    await h.tap('Remove paper');
    expect(find.textContaining(keptByGitHub), findsOneWidget);
    expect(
      find.textContaining(
        'from this device and, at the next sync, your other devices?',
      ),
      findsOneWidget,
    );
  });
}
