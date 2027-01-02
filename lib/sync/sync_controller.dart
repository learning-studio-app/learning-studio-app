/// Keeping the learning in a place the learner owns (R31): when it runs, what it
/// last said and the token, which is only ever in the secure store.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app/app_controller.dart';
import '../src/rust/api/types.dart';
import 'files_sheet.dart';

/// The GitHub token's name in the OS secure store.
const syncTokenName = 'sync.github';

const noSecureStore =
    "This device's secure store isn't available, so the GitHub sign-in can't "
    'be kept or read.';

class SyncController {
  SyncController(this.app);
  final AppController app;

  SyncStatus? status;

  /// The last run didn't get through; it is tried again later.
  bool behind = false;
  bool busy = false;
  bool storeMissing = false;
  bool _noToken = false;
  List<SyncNotice> notices = const [];

  bool get connected => status?.repository != null;

  /// Where the PDFs and pictures stand (R32.10); none when nothing is set up.
  SyncFiles? files;

  /// What the repository doesn't have yet, as the core last said.
  SyncPending? pending;

  /// Text and files are both where they should be.
  bool get allInStep =>
      !busy &&
      !moving &&
      !behind &&
      !(pending?.text ?? false) &&
      (pending?.files ?? 0) == 0 &&
      files?.question == null &&
      (files?.toUploadFiles ?? 0) + (files?.toDownloadFiles ?? 0) == 0;

  /// While files move, and what has moved so far.
  bool moving = false;
  FilesProgress? progress;

  /// Asked for while files were moving: done once they have.
  bool _again = false;

  /// The question was put away unanswered: not again until the app is opened
  /// again, or it is asked for.
  bool _putOff = false;
  bool _asking = false;

  StreamSubscription<bool>? _connection;

  FileState? stateOf(String paperId) =>
      files?.papers.where((p) => p.paperId == paperId).firstOrNull?.state;

  /// On opening the app: says what the connection is, then syncs.
  Future<void> start() async {
    final connection = app.services.connection;
    _connection ??= connection.changes.listen(_connectionIs);
    app.studio.syncSetConnection(
      mobileData: await connection.onMobileData().timeout(
        const Duration(seconds: 2),
        onTimeout: () => connection.handheld,
      ),
    );
    await run();
  }

  /// The connection as it is now; on Wi-Fi again, what waited for it goes.
  void _connectionIs(bool mobileData) {
    app.studio.syncSetConnection(mobileData: mobileData);
    final waited = (files?.onMobileData ?? false) && !mobileData;
    unawaited(waited ? run() : loadFiles());
  }

  /// Back in front: the change may have been missed while away.
  Future<void> recheck() async =>
      _connectionIs(await app.services.connection.onMobileData());

  void dispose() => unawaited(_connection?.cancel());

  Future<void> loadFiles() async {
    try {
      files = connected ? await app.studio.syncFiles() : null;
      pending = connected ? await app.studio.syncPending() : null;
    } catch (_) {
      return;
    }
    app.syncChanged();
  }

  /// What needs the learner, and shows as a dot on ⚙.
  SyncProblem? get problem => !connected
      ? null
      : _noToken
      ? SyncProblem.signInEnded
      : status?.problem;

  Future<String?> token() => app.services.secrets.read(syncTokenName);

  /// Reads where things stand. No network.
  Future<void> load() async {
    status = await app.studio.syncStatus();
    notices = await app.studio.syncNotices();
    app.syncChanged();
    await loadFiles();
  }

  /// On opening, after a lesson, going to the background and **Sync now**.
  /// Silent whatever happens: the status line says it.
  Future<void> run() async {
    if (moving) _again = true;
    if (busy || moving) return;
    busy = true;
    var inStep = false;
    try {
      status = await app.studio.syncStatus();
      if (!connected) return;
      // Before the network is waited for, so that the switches and totals are
      // there from the start, such as after a restart during an upload.
      await loadFiles();
      final String? key;
      try {
        key = await token();
        storeMissing = false;
      } catch (_) {
        storeMissing = true;
        return;
      }
      _noToken = key == null;
      notices = await app.studio.syncNotices();
      app.syncChanged();
      if (key == null) return;
      final result = await app.studio.syncNow(token: key);
      await take(result);
      inStep = result.outcome == SyncOutcome.inStep;
    } catch (_) {
      behind = true;
    } finally {
      busy = false;
      if (connected) app.syncChanged();
    }
    // Text first, always; then the files.
    if (inStep) await moveFiles();
  }

  /// The second step: PDFs and pictures. [getNow] is **Get it now**, whatever
  /// the connection and the switches say.
  Future<void> moveFiles({bool getNow = false}) async {
    if (moving || !connected) return;
    final String? key;
    try {
      key = await token();
    } catch (_) {
      storeMissing = true;
      app.syncChanged();
      return;
    }
    if (key == null) return;
    moving = true;
    app.syncChanged();
    // Asked for only while they move.
    final poll = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final now = app.studio.syncFilesProgress();
      if (now != progress) {
        progress = now;
        app.syncChanged();
      }
    });
    try {
      final result = await app.studio.syncFilesNow(token: key, getNow: getNow);
      // Only files moved: a lesson under another screen is as it was.
      await take(result, textToo: false);
      if (getNow && result.outcome != SyncOutcome.inStep) {
        app.toast(
          result.outcome == SyncOutcome.alreadyRunning
              ? 'Syncing now. Try again in a moment.'
              : "The files couldn't be fetched. Try again when you're online.",
        );
      }
    } catch (_) {
      behind = true;
    } finally {
      poll.cancel();
      progress = null;
      moving = false;
      await loadFiles();
    }
    if (_again) {
      _again = false;
      await run();
    } else {
      ask();
    }
  }

  /// The once-only question, when there is one and no lesson is open.
  void ask({bool again = false}) {
    if (again) _putOff = false;
    final question = files?.question;
    if (question == null || _asking || _putOff) return;
    // Nothing here ever appears inside a lesson.
    if (app.route.screen == Screen.study) return;
    final context = app.navigatorKey.currentContext;
    if (context == null) {
      // Before the first frame: once there is somewhere to ask.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => ask())
        ..scheduleFrame();
      return;
    }
    _asking = true;
    unawaited(
      askAboutFiles(context, question).then((choice) async {
        _asking = false;
        if (choice == null) {
          _putOff = true;
          return;
        }
        await answer(choice);
      }),
    );
  }

  Future<void> answer(FilesChoice choice) async {
    await app.studio.syncAnswerFiles(choice: choice);
    await loadFiles();
    await moveFiles();
  }

  Future<void> setKeepFiles(bool keep) async {
    await app.studio.syncSetKeepFiles(keep: keep);
    await loadFiles();
    await moveFiles();
  }

  Future<void> setFilesOnMobileData(bool use) async {
    await app.studio.syncSetFilesOnMobileData(useMobileData: use);
    await loadFiles();
    await moveFiles();
  }

  Future<void> largeNoticeSeen() async {
    await app.studio.syncFilesNoticeSeen();
    await loadFiles();
  }

  /// What a run or a setup came back with.
  Future<void> take(SyncResult result, {bool textToo = true}) async {
    status = result.status;
    _noToken = false;
    behind =
        result.outcome == SyncOutcome.offline ||
        result.outcome == SyncOutcome.failed ||
        result.outcome == SyncOutcome.checkFailed;
    notices = await app.studio.syncNotices();
    if (result.changed) {
      // A lesson left under another screen was read from the old data.
      if (textToo && app.route.screen != Screen.study) app.dropStudy();
      await app.refresh();
    } else {
      app.syncChanged();
    }
  }

  /// **Stop syncing**: everything stays; only the sign-in is forgotten.
  Future<void> stop() async {
    await app.studio.syncStop();
    try {
      await app.services.secrets.write(syncTokenName, null);
    } catch (_) {
      app.toast(noSecureStore);
    }
    behind = false;
    _noToken = false;
    await load();
  }

  Future<void> setConversations(bool include) async {
    await app.studio.syncSetIncludeConversations(include: include);
    await load();
  }

  Future<void> seen(String id) async {
    await app.studio.syncNoticeSeen(id: id);
    notices = [
      for (final n in notices)
        if (n.id != id) n,
    ];
    app.syncChanged();
  }
}
