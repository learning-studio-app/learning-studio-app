/// The status line, the dot on ⚙ and Today's sentences about sync (UX §7.11).
/// Nothing here ever appears inside a lesson.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../knowledge/topic_page.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import '../src/rust/api/types.dart';
import 'files_copy.dart';
import 'files_widgets.dart';
import 'sync_page.dart';
import 'sync_setup.dart';

/// "4 minutes ago".
String ago(int ms, DateTime now) {
  final passed = now.difference(DateTime.fromMillisecondsSinceEpoch(ms));
  String said(int n, String unit) => '$n $unit${n == 1 ? '' : 's'} ago';
  if (passed.inMinutes < 1) return 'just now';
  if (passed.inHours < 1) return said(passed.inMinutes, 'minute');
  if (passed.inDays < 1) return said(passed.inHours, 'hour');
  return said(passed.inDays, 'day');
}

/// ⚙ needs a look: only for the problems.
class SyncDot extends StatelessWidget {
  const SyncDot({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      AppScope.of(context).sync.problem == null
      ? child
      : Stack(
          alignment: Alignment.topRight,
          children: [
            child,
            Positioned(
              top: 8,
              right: 8,
              child: Semantics(
                label: 'Syncing needs you',
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: context.colors.sevSevere,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ],
        );
}

/// One quiet line, or a problem and its one button. Nothing when not set up.
class SyncStatusLine extends StatelessWidget {
  const SyncStatusLine({super.key, this.here = false});

  /// On **Where your learning is kept**, which also says when it is running.
  final bool here;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final sync = app.sync;
    final status = sync.status;
    if (status == null || status.repository == null) {
      return const SizedBox.shrink();
    }
    final problem = sync.problem;
    if (problem != null) return _Problem(problem, status.repository!);
    final at = status.lastSuccessMs;
    final when = at == null ? null : ago(at.toInt(), DateTime.now());
    final line = sync.storeMissing
        ? noSecureStoreLine
        : here && sync.progress != null
        ? progressLine(sync.progress!)
        : here && (sync.busy || sync.moving || status.syncing)
        ? 'Catching up…'
        : sync.behind || when == null
        ? '${when == null ? 'Not in step yet' : 'Last in step $when'}. '
              "Will try when you're online."
        : '${here ? 'In step · $when' : 'In step with GitHub · $when'}'
              '${_waiting(sync.files)}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        line,
        style: context.text.small.copyWith(color: context.colors.ink2),
      ),
    );
  }
}

/// " · 2 files waiting for Wi-Fi", which is never an error.
String _waiting(SyncFiles? files) {
  if (files == null || !files.onMobileData || files.useMobileData) return '';
  final n = files.toUploadFiles + files.toDownloadFiles;
  return n == 0 ? '' : ' · ${plural(n, 'file')} waiting for Wi-Fi';
}

const noSecureStoreLine =
    "This device's secure store isn't available, so it isn't in step.";

class _Problem extends StatelessWidget {
  const _Problem(this.problem, this.repository);
  final SyncProblem problem;
  final String repository;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    void open() =>
        unawaited(app.services.openUrl('https://github.com/$repository'));
    final (words, button, onPressed) = switch (problem) {
      SyncProblem.signInEnded => (
        'GitHub sign-in has ended.',
        'Sign in again',
        () => unawaited(SyncSetupScreen.signInAgain(context)),
      ),
      SyncProblem.repositoryPublic => (
        'This repository is now public. Syncing has stopped so your answers '
            "aren't published.",
        'Open on GitHub',
        open,
      ),
      SyncProblem.repositoryMissing => (
        "The repository can't be found.",
        'Choose it again',
        () => unawaited(SyncSetupScreen.open(context)),
      ),
      SyncProblem.placeFull => ('GitHub is full.', 'Open GitHub', open),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(words, style: context.text.label),
          ),
          AppButton(button, kind: ButtonKind.outlined, onPressed: onPressed),
        ],
      ),
    );
  }
}

/// Today: "I kept both", once; and after the first finished lesson, the one
/// offer to keep this elsewhere too.
class SyncOnToday extends StatefulWidget {
  const SyncOnToday({super.key, required this.seriesId, required this.offer});
  final String seriesId;
  final bool offer;

  @override
  State<SyncOnToday> createState() => _SyncOnTodayState();
}

class _SyncOnTodayState extends State<SyncOnToday> {
  late AppController _app;
  final _shown = <String>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppScope.of(context);
  }

  @override
  void dispose() {
    final app = _app;
    final shown = _shown.toList();
    // Said once: leaving Today is having seen it.
    scheduleMicrotask(() async {
      for (final id in shown) {
        await app.sync.seen(id);
      }
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sync = AppScope.of(context).sync;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LargeRepositoryNotice(),
        for (final notice in sync.notices) ...[
          _line(context, notice),
          const SizedBox(height: 8),
        ],
        if (widget.offer && sync.status != null && !sync.connected)
          Align(
            alignment: Alignment.centerLeft,
            child: LinkText(
              'Keep this on your other devices too',
              onTap: () => SyncPage.open(context),
            ),
          ),
      ],
    );
  }

  Widget _line(BuildContext context, SyncNotice notice) {
    _shown.add(notice.id);
    final words = switch (notice.kind) {
      SyncNoticeKind.page =>
        'Two of your devices both changed the same paragraph about '
            '${notice.title}. I kept both.',
      SyncNoticeKind.note =>
        'Two of your devices both changed the note "${notice.title}". I kept '
            'both as two notes.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: TeacherVoice(
            child: MarkdownView(words, style: voiceStyle(context)),
          ),
        ),
        if (notice.topicId case final topic?)
          Align(
            alignment: Alignment.centerRight,
            child: LinkText(
              'Look',
              onTap: () => openTopic(context, widget.seriesId, topic),
            ),
          ),
      ],
    );
  }
}
