import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../app/shell.dart';
import '../lesson/ask_text.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/markdown/inline.dart';
import 'data_actions.dart';

const tutorModels = {
  'claude-opus-5-6': ('Opus 5.6', 'Most capable; highest cost per question.'),
  'claude-sonnet-5-6': ('Sonnet 5.6', 'Balanced cost and quality.'),
  'claude-haiku-5-5': ('Haiku 5.5', 'Fastest and cheapest.'),
};

const _sections = ['Appearance', 'Storage', 'AI tutor', 'Data', 'About'];

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int _section = 0;
  final _tutor = GlobalKey();
  bool _opened = false;

  /// "Set up a model" on Today arrives at the teacher's section.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_opened) return;
    _opened = true;
    if (AppScope.of(context).route.id != 'tutor') return;
    _section = 2;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _tutor.currentContext;
      if (target != null) Scrollable.ensureVisible(target);
    });
  }

  Widget _build(int index) => switch (index) {
    0 => const _Appearance(),
    1 => const _Storage(),
    2 => const _Tutor(),
    3 => const _Data(),
    _ => const _About(),
  };

  Widget _titled(int index) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionTitle(_sections[index], top: 0),
      _build(index),
      const Rule(space: 24),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final page = layout.compact
        ? SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                for (var i = 0; i < _sections.length; i++)
                  KeyedSubtree(key: i == 2 ? _tutor : null, child: _titled(i)),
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
                    for (var i = 0; i < _sections.length; i++)
                      Tappable(
                        onTap: () => setState(() => _section = i),
                        selected: i == _section,
                        background: i == _section
                            ? context.colors.accentTint
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(_sections[i], style: context.text.label),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(32),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: _titled(_section),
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
              child: Slider(
                value: size.toDouble(),
                max: 4,
                divisions: 4,
                semanticFormatterCallback: (v) =>
                    'Reading size ${v.round() + 1} of 5',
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
          maxLines: 2,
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
        Text(s.title, style: context.text.button),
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

class _Tutor extends StatefulWidget {
  const _Tutor();

  @override
  State<_Tutor> createState() => _TutorState();
}

class _TutorState extends State<_Tutor> {
  final _key = TextEditingController();
  bool _testing = false;
  String? _status;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _test(AppController app, String key) async {
    setState(() {
      _testing = true;
      _status = null;
    });
    String status;
    try {
      await app.studio.testTutorKey(apiKey: key);
      status = 'The key works.';
    } on StudioError catch (e) {
      status = tutorError(e.kind).$1;
      if (e.kind == ErrorKind.offline) {
        status = 'Offline. The key was not tested.';
      }
    }
    if (mounted) {
      setState(() {
        _testing = false;
        _status = status;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final saved = app.apiKey;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Optional. With your own Claude API key, each question also gets a '
          'written answer. Everything else works without it.',
          style: context.text.label,
        ),
        const SizedBox(height: 12),
        if (saved == null) ...[
          TextField(
            controller: _key,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            style: context.text.label,
            decoration: const InputDecoration(hintText: 'Claude API key'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          AppButton(
            'Save key',
            kind: ButtonKind.outlined,
            onPressed: _key.text.trim().isEmpty
                ? null
                : () async {
                    final key = _key.text.trim();
                    try {
                      await app.setApiKey(key);
                    } catch (_) {
                      setState(
                        () => _status =
                            'The key could not be stored securely on this '
                            'device.',
                      );
                      return;
                    }
                    _key.clear();
                    setState(() => _status = 'Saved');
                  },
          ),
        ] else ...[
          Text(
            'Key saved, ending ${saved.length > 4 ? saved.substring(saved.length - 4) : '••••'}',
            style: context.text.meta,
          ),
          Wrap(
            spacing: 8,
            children: [
              AppButton(
                _testing ? 'Testing…' : 'Test key',
                kind: ButtonKind.outlined,
                onPressed: _testing ? null : () => _test(app, saved),
              ),
              AppButton(
                'Remove key',
                onPressed: () async {
                  await app.setApiKey(null);
                  setState(() => _status = null);
                },
              ),
            ],
          ),
        ],
        if (_status != null) Text(_status!, style: context.text.label),
        const SizedBox(height: 16),
        Text('Model', style: context.text.label),
        const SizedBox(height: 4),
        for (final MapEntry(key: id, value: (name, note))
            in tutorModels.entries)
          Tappable(
            onTap: () => app.saveSettings(tutorModel: id),
            checked: app.settings.tutorModel == id,
            inGroup: true,
            child: Row(
              children: [
                Icon(
                  app.settings.tutorModel == id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 20,
                  color: context.colors.accent,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: context.text.label),
                      Text(note, style: context.text.small),
                    ],
                  ),
                ),
              ],
            ),
          ),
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
    app.study?.dispose();
    app.study = null;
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
              'This deletes your progress, questions and reviews for this '
              'course on this device. Type the course title to confirm.',
              style: context.text.body,
            ),
            const SizedBox(height: 12),
            Text(widget.title, style: context.text.label),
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
