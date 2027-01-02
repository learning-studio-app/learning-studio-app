/// Settings → **Where your learning is kept** (UX §7.11, R31).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../knowledge/page.dart';
import '../widgets/controls.dart';
import 'files_widgets.dart';
import 'sync_setup.dart';
import 'sync_widgets.dart';

class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  static Future<void> open(BuildContext context) =>
      openScreen<void>(context, const SyncPage());

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  /// Just stopped: the link to take the access away on GitHub shows.
  bool _stopped = false;

  Future<void> _stop(AppController app) async {
    final yes = await confirm(
      context,
      message:
          'Everything stays on this device and in GitHub. This device forgets '
          'its sign-in.',
      action: 'Stop',
    );
    if (!yes) return;
    try {
      await app.sync.stop();
    } catch (_) {
      app.toast('Syncing could not be stopped.');
      return;
    }
    if (mounted) setState(() => _stopped = true);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final sync = app.sync;
    final status = sync.status;
    final text = context.text;
    final quiet = text.small.copyWith(color: context.colors.ink2);
    final repository = status?.repository;
    final what = Align(
      alignment: Alignment.centerLeft,
      child: LinkText(
        'What is kept in step, and what never is',
        onTap: () => showWhatSyncs(context),
      ),
    );
    return KnowledgePage(
      title: 'Where your learning is kept',
      children: [
        if (repository == null) ...[
          Text('This device only', style: text.button),
          Text(
            'Nothing leaves this device. Use Export to make a copy.',
            style: text.label,
          ),
          if (_stopped)
            Align(
              alignment: Alignment.centerLeft,
              child: LinkText(
                "Remove Learning Studio's access on GitHub",
                onTap: () => unawaited(
                  app.services.openUrl(app.studio.syncInfo().accessUrl),
                ),
              ),
            ),
          const SizedBox(height: 24),
          Text(
            'Keep it in step with your other devices, in a place you own:',
            style: text.label,
          ),
          const SizedBox(height: 8),
          Tappable(
            onTap: () => SyncSetupScreen.open(context),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: context.colors.surface,
                border: Border.all(color: context.colors.ruleStrong),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('A private GitHub repository', style: text.button),
                  Text(
                    'Works on every device and with the plugin. Keeps a '
                    'history.',
                    style: quiet,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Set up ›',
                    style: text.button.copyWith(color: context.colors.accent),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          what,
        ] else ...[
          Text('A private GitHub repository', style: text.button),
          Text(repository, style: text.label),
          const SyncStatusLine(here: true),
          if (sync.problem == null)
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                'Sync now',
                kind: ButtonKind.outlined,
                onPressed: sync.busy
                    ? null
                    : () {
                        if (sync.moving) {
                          app.toast('Syncs again once the files have moved.');
                        }
                        unawaited(sync.run());
                      },
              ),
            ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              'Include conversations with your teacher',
              style: text.label,
            ),
            value: status!.includeConversations,
            onChanged: (on) => unawaited(sync.setConversations(on)),
          ),
          const FilesSettings(),
          Align(
            alignment: Alignment.centerLeft,
            child: LinkText(
              'Move to another place',
              onTap: () =>
                  SyncSetupScreen.open(context, movingFrom: repository),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: LinkText('Stop syncing', onTap: () => _stop(app)),
          ),
          what,
        ],
      ],
    );
  }
}

/// The two columns of R31.6.
Future<void> showWhatSyncs(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) {
    final app = AppScope.of(context);
    Widget column(String title, List<String> lines) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(title, style: context.text.button)),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(line, style: context.text.label),
          ),
      ],
    );
    final kept = column('Kept in step', [
      'Your answers and progress',
      'Your topics and their pages',
      'Your notes, highlights and handwriting',
      'Your papers list',
      app.sync.files?.keepFiles ?? true
          ? 'PDF files and pictures, up to 50 MB each. The history in your '
                'repository keeps deleted ones'
          : 'Not your PDF files and pictures (switched off)',
      app.sync.status?.includeConversations ?? true
          ? 'Your conversations with the teacher'
          : 'Not your conversations with the teacher (switched off)',
    ]);
    final stays = column('Stays on this device', [
      'Keys and sign-ins',
      'The model you chose and what it may see',
      'PDF files and pictures over 50 MB',
      'Downloaded courses',
      'Pause and other settings',
    ]);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (context.layout.largeText) ...[
                kept,
                const SizedBox(height: 16),
                stays,
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: kept),
                    const SizedBox(width: 16),
                    Expanded(child: stays),
                  ],
                ),
              const SizedBox(height: 16),
              AppButton(
                'Close',
                autofocus: true,
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
      ),
    );
  },
);
