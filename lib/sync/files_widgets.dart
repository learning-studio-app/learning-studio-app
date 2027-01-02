/// PDFs and pictures in step (R32.10, UX §7.12): where one file stands, **Get it
/// now**, and their part of Settings → Sync.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import 'files_copy.dart';

/// **Get it now** fetches all that wait, so it says their size first when that
/// is more than the one on the line.
Future<void> getFilesNow(BuildContext context) async {
  final sync = AppScope.of(context).sync;
  final files = sync.files;
  if (files == null) return;
  if (files.toDownloadFiles > 1) {
    final yes = await confirm(
      context,
      message:
          'This gets all ${files.toDownloadFiles} files that are waiting, '
          '${fileSize(files.toDownloadBytes.toInt())}.',
      action: 'Get them',
    );
    if (!yes) return;
  }
  await sync.moveFiles(getNow: true);
}

/// Where a deletion reaches: the record leaves the other devices too.
String removedFrom(AppController app) => app.sync.connected
    ? 'from this device and, at the next sync, your other devices'
    : 'from this device';

/// The sentence a delete confirmation adds while a repository is in use.
String? keptByGitHubLine(AppController app) =>
    app.sync.connected ? keptByGitHub : null;

/// [fileStateLine] of one paper's or picture's file; null when no repository is
/// in use or there is nothing to say.
String? fileLineOf(AppController app, String paperId) {
  final files = app.sync.files;
  final file = files?.papers.where((p) => p.paperId == paperId).firstOrNull;
  return fileStateLine(
    file?.state,
    file?.bytes.toInt() ?? 0,
    keeps: files?.keepFiles ?? true,
    asking: files?.question != null,
  );
}

/// Where a paper's or picture's file stands, when that needs saying. Nothing
/// when no repository is in use.
class FileLine extends StatelessWidget {
  const FileLine({super.key, required this.paperId, this.filled = false});
  final String paperId;

  /// **Get it now** as the page's one button.
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final line = fileLineOf(app, paperId);
        if (line == null) return const SizedBox.shrink();
        final waiting = app.sync.stateOf(paperId) == FileState.toDownload;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                line,
                style: context.text.small.copyWith(color: context.colors.ink2),
              ),
              if (waiting && !app.sync.moving)
                AppButton(
                  'Get it now',
                  kind: filled ? ButtonKind.filled : ButtonKind.text,
                  onPressed: () => unawaited(getFilesNow(context)),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The thin line while files move; nothing otherwise.
class FilesProgressLine extends StatelessWidget {
  const FilesProgressLine({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final p = app.sync.progress;
        if (p == null) return const SizedBox.shrink();
        final total = p.totalBytes.toInt();
        return Semantics(
          container: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(
                  minHeight: 2,
                  value: total <= 0 ? null : p.doneBytes.toInt() / total,
                ),
                const SizedBox(height: 4),
                Text(
                  progressLine(p),
                  style: context.text.small.copyWith(
                    color: context.colors.ink2,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The 1 GB notice: said once, and kept on the screen that said it.
class LargeRepositoryNotice extends StatefulWidget {
  const LargeRepositoryNotice({super.key});

  @override
  State<LargeRepositoryNotice> createState() => _LargeRepositoryNoticeState();
}

class _LargeRepositoryNoticeState extends State<LargeRepositoryNotice> {
  bool _said = false;

  @override
  Widget build(BuildContext context) {
    final sync = AppScope.of(context).sync;
    if (!_said && (sync.files?.largeNotice ?? false)) {
      _said = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(sync.largeNoticeSeen()),
      );
    }
    if (!_said) return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(repositoryLarge, style: context.text.label),
      ),
    );
  }
}

/// Settings → Sync: the two switches and how much there is.
class FilesSettings extends StatelessWidget {
  const FilesSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final sync = app.sync;
    final files = sync.files;
    if (files == null) return const SizedBox.shrink();
    final text = context.text;
    final quiet = text.small.copyWith(color: context.colors.ink2);
    final inStep = files.papers
        .where((p) => p.state == FileState.inStep)
        .length;
    const here = [FileState.deviceOnly, FileState.tooLarge, FileState.noRoom];
    final only = files.papers.where((p) => here.contains(p.state)).length;
    final waiting = [
      if (files.toUploadFiles > 0)
        '${files.toUploadFiles} to send, '
            '${fileSize(files.toUploadBytes.toInt())}',
      if (files.toDownloadFiles > 0)
        '${files.toDownloadFiles} to get, '
            '${fileSize(files.toDownloadBytes.toInt())}',
    ];
    Widget line(String words, [TextStyle? style]) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(words, style: style ?? quiet),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('Keep PDFs and pictures in step', style: text.label),
          value: files.keepFiles,
          onChanged: (on) => unawaited(sync.setKeepFiles(on)),
        ),
        if (!files.keepFiles)
          line(
            'Off: new PDFs and pictures stay on this device. Copies already in '
            'your repository stay there, and nothing is fetched from it.',
          )
        else if (!app.services.connection.handheld && !files.useMobileData)
          line(
            'Files wait for Wi-Fi rather than use mobile data. This computer '
            'always counts as Wi-Fi.',
          ),
        if (files.keepFiles && app.services.connection.handheld)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Use mobile data for files', style: text.label),
            subtitle: Text(
              files.useMobileData
                  ? 'Files go over Wi-Fi and mobile data.'
                  : 'Files wait for Wi-Fi.',
              style: quiet,
            ),
            value: files.useMobileData,
            onChanged: (on) => unawaited(sync.setFilesOnMobileData(on)),
          ),
        if (files.question != null)
          LinkText(
            'Choose what happens to your files',
            onTap: () => sync.ask(again: true),
          ),
        line('${plural(inStep, 'file')} in step'),
        if (only > 0) line('${plural(only, 'file')} only on this device'),
        if (waiting.isNotEmpty) line('Waiting: ${waiting.join(' · ')}'),
        line(
          'Files kept in step: ${fileSize(files.storedBytes.toInt())} of '
          '${fileSize(files.limitBytes.toInt())}',
        ),
        line('On this device: ${fileSize(files.deviceBytes.toInt())}'),
        if (files.full)
          line(
            'Your repository is full, so new files stay on this device.',
            text.label,
          ),
        const FilesProgressLine(),
        if (files.toDownloadFiles > 0 && !sync.moving)
          AppButton(
            'Get it now',
            kind: ButtonKind.outlined,
            onPressed: () => unawaited(getFilesNow(context)),
          ),
        const LargeRepositoryNotice(),
        const SizedBox(height: 8),
      ],
    );
  }
}
