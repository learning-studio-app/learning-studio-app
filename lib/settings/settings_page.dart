import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../knowledge/sharing_sheet.dart';
import '../knowledge/suggestions_switch.dart';
import '../knowledge/topic_actions.dart';
import '../knowledge/topics_screen.dart';
import '../app/shell.dart';
import '../src/rust/api/types.dart';
import '../sync/sync_page.dart';
import '../sync/sync_widgets.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/markdown/inline.dart';
import '../widgets/track_slider.dart';
import '../widgets/markdown/maths.dart';
import 'data_actions.dart';
import 'provider_setup.dart';
import 'providers.dart';
import 'voice_settings.dart';

typedef _Entry = (String title, Widget body);

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// The teacher's section comes first, so "Set up a model" lands on it.
  int _section = 0;

  Widget _titled(_Entry section) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionTitle(section.$1, top: 0),
      section.$2,
      const Rule(space: 24),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final sections = <_Entry>[
      (
        'Teacher model',
        const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TeacherModelSettings(),
            SharingChoice(),
            SuggestionsSwitch(),
            PauseSwitch(),
          ],
        ),
      ),
      if (AppScope.of(context).services.speech.canSpeak)
        ('Voice', const VoiceSettings()),
      ('Appearance', const _Appearance()),
      ('Storage', const _Storage()),
      ('Data', const _Data()),
      ('About', const _About()),
    ];
    final section = _section.clamp(0, sections.length - 1);
    final end = EdgeInsets.only(bottom: context.bottomInset);
    final page = layout.compact
        ? SingleChildScrollView(
            padding: const EdgeInsets.all(16).add(end),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _Kept(),
                const Rule(space: 12),
                if (AppScope.of(context).seriesId case final series?) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: LinkText(
                      'Your topics',
                      onTap: () => TopicsScreen.open(context, series),
                    ),
                  ),
                  const Rule(space: 12),
                ],
                for (final entry in sections) _titled(entry),
              ],
            ),
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: layout.medium ? 200 : 240,
                decoration: BoxDecoration(
                  border: Border(right: BorderSide(color: context.colors.rule)),
                ),
                child: ListView(
                  children: [
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: _Kept(),
                    ),
                    const Rule(space: 4),
                    for (var i = 0; i < sections.length; i++)
                      Tappable(
                        onTap: () => setState(() => _section = i),
                        selected: i == section,
                        background: i == section
                            ? context.colors.accentTint
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            sections[i].$1,
                            style: context.text.label,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  key: ValueKey(section),
                  padding: const EdgeInsets.all(32).add(end),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: _titled(sections[section]),
                    ),
                  ),
                ),
              ),
            ],
          );
    return Column(
      children: [
        const PageBar(title: 'Settings'),
        const Rule(),
        Expanded(child: page),
      ],
    );
  }
}

class _Appearance extends StatelessWidget {
  const _Appearance();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final size = app.settings.readingSize;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Theme', style: context.text.label),
        const SizedBox(height: 8),
        Segmented<ThemeChoice>(
          options: const {
            ThemeChoice.system: 'System',
            ThemeChoice.light: 'Light',
            ThemeChoice.dark: 'Dark',
          },
          value: app.settings.theme,
          onChanged: (v) => app.saveSettings(theme: v),
        ),
        const SizedBox(height: 24),
        Text('Reading size', style: context.text.label),
        Row(
          children: [
            ExcludeSemantics(child: Text('A', style: context.text.small)),
            Expanded(
              child: TrackSlider(
                label: 'Reading size',
                value: size.toDouble(),
                max: 4,
                divisions: 4,
                format: (v) => 'Reading size ${v.round() + 1} of 5',
                onChanged: (v) => app.saveSettings(readingSize: v.round()),
              ),
            ),
            ExcludeSemantics(child: Text('A', style: context.text.display)),
          ],
        ),
        Text.rich(
          inlineSpan(
            context,
            'The gradient flows back through `jax.vjp`: ∂f/∂xⱼ ≈ uᵀ·J',
            context.text.body,
          ),
        ),
        const SizedBox(height: 24),
        Text('Pace', style: context.text.label),
        const SizedBox(height: 8),
        Segmented<Pace>(
          options: const {
            Pace.withTeacher: 'With the teacher',
            Pace.onMyOwn: 'On my own',
          },
          value: app.settings.pace,
          onChanged: (v) {
            app.saveSettings(pace: v);
            app.study?.notify();
          },
        ),
      ],
    );
  }
}

class _Storage extends StatelessWidget {
  const _Storage();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Loader<List<CourseStorage>>(
      id: 'storage',
      version: app.version,
      load: app.studio.storage,
      builder: (context, courses) {
        if (courses.isEmpty) {
          return Text('No courses installed.', style: context.text.label);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final s in courses) _course(context, app, s)],
        );
      },
    );
  }

  Widget _course(BuildContext context, AppController app, CourseStorage s) {
    final key = 'course:${s.seriesId}';
    final download = app.downloads[key];
    final cached = s.mediaBytesCached.toInt();
    final total = s.mediaBytesTotal.toInt();
    final progress = download?.progress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(plainLabel(context, s.title), style: context.text.button),
        Text(
          'Text ${megabytes(s.textBytes.toInt())} · media '
          '${megabytes(cached)} of ${megabytes(total)}',
          style: context.text.meta,
        ),
        if (download != null && download.running) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: progress == null || progress.bytesTotal == BigInt.zero
                ? 0
                : progress.bytesDone.toInt() / progress.bytesTotal.toInt(),
            semanticsLabel: 'Download progress',
          ),
          AppButton('Cancel', onPressed: () => app.cancelDownloads(s.seriesId)),
        ],
        if (download?.error != null)
          Text('The download did not finish.', style: context.text.label),
        Wrap(
          spacing: 8,
          children: [
            if (cached < total && !(download?.running ?? false))
              AppButton(
                'Download all · ${megabytes(total - cached)}',
                onPressed: () => app.download(
                  key,
                  app.studio.downloadMedia(seriesId: s.seriesId),
                ),
              ),
            if (cached > 0)
              AppButton(
                'Remove media',
                onPressed: () async {
                  final yes = await confirm(
                    context,
                    message:
                        'Remove downloaded media? Your progress is not '
                        'affected.',
                    action: 'Remove',
                  );
                  if (yes) {
                    await app.mutate(
                      () => app.studio.removeMedia(seriesId: s.seriesId),
                    );
                  }
                },
              ),
            AppButton(
              'Remove course',
              kind: ButtonKind.text,
              onPressed: () async {
                final yes = await confirm(
                  context,
                  message:
                      'Remove ${s.title} from this device? Your progress, '
                      'questions and notes are kept.',
                  action: 'Remove',
                );
                if (!yes) return;
                final removed = await app.mutate(
                  () => app.studio.removeCourse(seriesId: s.seriesId),
                );
                if (removed && app.seriesId == null) {
                  app.stack = const [AppRoute(Screen.library)];
                  await app.refresh();
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}

class _Data extends StatelessWidget {
  const _Data();

  Future<void> _reset(BuildContext context, AppController app) async {
    final overview = app.overview;
    if (overview == null) return;
    final typed = await showDialog<bool>(
      context: context,
      builder: (context) => _ResetDialog(title: overview.title),
    );
    if (typed != true) return;
    app.dropStudy();
    await app.mutate(
      () => app.studio.resetProgress(seriesId: overview.seriesId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            AppButton(
              'Export my data',
              kind: ButtonKind.outlined,
              onPressed: () => exportData(app),
            ),
            AppButton(
              'Import data',
              kind: ButtonKind.outlined,
              onPressed: () => importData(context, app),
            ),
          ],
        ),
        if (app.overview != null) ...[
          const SizedBox(height: 16),
          AppButton(
            'Reset progress',
            kind: ButtonKind.danger,
            onPressed: () => _reset(context, app),
          ),
        ],
      ],
    );
  }
}

class _ResetDialog extends StatefulWidget {
  const _ResetDialog({required this.title});
  final String title;

  @override
  State<_ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends State<_ResetDialog> {
  String _typed = '';

  @override
  Widget build(BuildContext context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'This deletes your progress, questions, conversations and '
              'reviews for this course on this device. Your notes are kept. Type '
              'the course title to confirm.',
              style: context.text.body,
            ),
            const SizedBox(height: 12),
            Text(plainLabel(context, widget.title), style: context.text.label),
            const SizedBox(height: 8),
            TextField(
              autofocus: true,
              style: context.text.label,
              decoration: const InputDecoration(hintText: 'Course title'),
              onChanged: (v) => setState(() => _typed = v),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              children: [
                AppButton(
                  'Reset progress',
                  kind: ButtonKind.danger,
                  onPressed: _typed.trim() == widget.title
                      ? () => Navigator.pop(context, true)
                      : null,
                ),
                AppButton(
                  'Cancel',
                  onPressed: () => Navigator.pop(context, false),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _About extends StatelessWidget {
  const _About();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final overview = app.overview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Learning Studio ${app.services.version}',
          style: context.text.label,
        ),
        if (overview != null)
          Text(
            '${overview.title} at ${overview.commit.length > 12 ? overview.commit.substring(0, 12) : overview.commit}',
            style: context.text.meta,
          ),
        AppButton(
          'Licences',
          onPressed: () => showLicensePage(
            context: context,
            applicationName: 'Learning Studio',
            applicationVersion: app.services.version,
          ),
        ),
        const SizedBox(height: 8),
        Text(privacyStatement, style: context.text.body),
      ],
    );
  }
}

/// **Where your learning is kept**, the first row of Settings.
class _Kept extends StatelessWidget {
  const _Kept();

  @override
  Widget build(BuildContext context) {
    return SyncDot(
      child: Align(
        alignment: Alignment.centerLeft,
        child: LinkText(
          'Where your learning is kept',
          onTap: () => SyncPage.open(context),
        ),
      ),
    );
  }
}
