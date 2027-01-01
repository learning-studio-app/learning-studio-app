/// Keeping the learning in a place the learner owns (R31): when it runs, what it
/// last said and the token, which is only ever in the secure store.
library;

import '../app/app_controller.dart';
import '../src/rust/api/types.dart';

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
  }

  /// On opening, after a lesson, going to the background and **Sync now**.
  /// Silent whatever happens: the status line says it.
  Future<void> run() async {
    if (busy) return;
    busy = true;
    try {
      status = await app.studio.syncStatus();
      if (!connected) return;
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
      await take(await app.studio.syncNow(token: key));
    } catch (_) {
      behind = true;
    } finally {
      busy = false;
      if (connected) app.syncChanged();
    }
  }

  /// What a run or a setup came back with.
  Future<void> take(SyncResult result) async {
    status = result.status;
    _noToken = false;
    behind =
        result.outcome == SyncOutcome.offline ||
        result.outcome == SyncOutcome.failed ||
        result.outcome == SyncOutcome.checkFailed;
    notices = await app.studio.syncNotices();
    if (result.changed) {
      // A lesson left under another screen was read from the old data.
      if (app.route.screen != Screen.study) app.dropStudy();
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
