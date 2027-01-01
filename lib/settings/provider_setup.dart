import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../app/keys.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import 'provider_draft.dart';
import 'providers.dart';

const _storeUnavailable =
    "This device's secure storage is not available, so a key cannot be saved or "
    'read. The teacher still works from the course.';

const _phoneHelp =
    'On the computer, let the server accept connections from your network '
    '(Ollama: start it with OLLAMA_HOST=0.0.0.0). Then enter the computer\'s '
    'address here, for example http://192.168.1.20:11434/v1. Both devices must '
    'be on the same network. The first time, allow Learning Studio to find '
    'devices on your local network.';

/// Settings → Teacher model (UX §7.5).
class TeacherModelSettings extends StatefulWidget {
  const TeacherModelSettings({super.key});

  @override
  State<TeacherModelSettings> createState() => _TeacherModelSettingsState();
}

class _TeacherModelSettingsState extends State<TeacherModelSettings> {
  /// The form on screen; null is "From the course only".
  ProviderKind? _open;
  bool _seeded = false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final active = app.settings.activeProvider;
    if (!_seeded) {
      _seeded = true;
      // Keys of earlier builds are moved when keys are first wanted.
      unawaited(app.keysReady());
      _open = active;
    }
    final open = _open;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'The teacher always works from the course. A model lets it read what '
          'you write and reply.',
          style: context.text.label,
        ),
        const SizedBox(height: 8),
        _Choice(
          label: 'From the course only',
          chosen: open == null,
          inUse: active == null,
          onTap: () {
            setState(() => _open = null);
            if (active != null) app.saveSettings(activeProvider: () => null);
          },
        ),
        for (final kind in ProviderKind.values)
          _Choice(
            label: kind == ProviderKind.local
                ? 'Local server (Ollama, MLX, any OpenAI-compatible)'
                : providerName(kind),
            chosen: open == kind,
            inUse: active == kind,
            onTap: () => setState(() => _open = kind),
          ),
        const SizedBox(height: 12),
        if (open == null)
          Text(courseOnlyPrivacy, style: context.text.label)
        else
          _ProviderForm(
            key: ValueKey(open),
            draft: app.providerDrafts.putIfAbsent(
              open,
              () => ProviderDraft(
                open,
                app.settings.providers.where((p) => p.kind == open).firstOrNull,
              ),
            ),
          ),
        const Rule(space: 16),
        const _ReplyLimit(),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.chosen,
    required this.inUse,
    required this.onTap,
  });

  final String label;
  final bool chosen;
  final bool inUse;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tappable(
    onTap: onTap,
    checked: chosen,
    inGroup: true,
    // Read as one phrase, not two words run together.
    label: inUse ? '$label, in use' : null,
    child: Row(
      children: [
        Icon(
          chosen ? Icons.radio_button_checked : Icons.radio_button_unchecked,
          size: 20,
          color: context.colors.accent,
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(label, style: context.text.label)),
        if (inUse) ...[
          const SizedBox(width: 8),
          Text(
            'In use',
            style: context.text.small.copyWith(color: context.colors.accent),
          ),
        ],
      ],
    ),
  );
}

class _ProviderForm extends StatefulWidget {
  const _ProviderForm({super.key, required this.draft});
  final ProviderDraft draft;

  @override
  State<_ProviderForm> createState() => _ProviderFormState();
}

class _ProviderFormState extends State<_ProviderForm> {
  ProviderDraft get draft => widget.draft;
  ProviderKind get kind => draft.kind;
  bool get local => kind == ProviderKind.local;
  late AppController app;
  bool _read = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    app = AppScope.of(context);
    if (!_read) {
      _read = true;
      _readKey(draft.url.text);
    }
  }

  /// The saved key, if it was entered for [url]'s server. A store that cannot
  /// be read is said so.
  Future<String?> _readKey(String url) async {
    StoredKey? stored;
    try {
      var read = app.keysReady().then(
        (_) => app.services.secrets.readKey(kind),
      );
      // See [AppController.activeKey].
      if (local) {
        read = read.timeout(AppController.localKeyWait, onTimeout: () => null);
      }
      stored = await read;
      draft
        ..last4 = stored == null ? null : _last4(stored.key)
        ..keyOrigin = stored?.origin
        ..keyError = null;
    } catch (_) {
      draft
        ..last4 = null
        ..keyError = _storeUnavailable;
    }
    draft.changed();
    return stored?.keyFor(url);
  }

  /// What a call to [url] carries: the key being typed, else the saved one.
  Future<String?> _keyFor(String url) async {
    final typed = draft.typedKey;
    return typed.isNotEmpty ? typed : await _readKey(url);
  }

  static String _last4(String key) =>
      key.length > 4 ? key.substring(key.length - 4) : '••••';

  List<ProviderProfile> get _others => [
    for (final p in app.settings.providers)
      if (p.kind != kind) p,
  ];

  /// Drops this kind's profile, and stops using it if it is the one in use.
  Future<void> _forgetSaved() async {
    final active = app.settings.activeProvider == kind;
    if (!active && app.settings.providers.every((p) => p.kind != kind)) return;
    await app.saveSettings(
      providers: _others,
      activeProvider: active ? () => null : null,
    );
  }

  /// Stores [value] bound to [url]'s server. False when it could not be.
  Future<bool> _storeKey(String value, String url) async {
    try {
      app.studio.hostClass(baseUrl: url);
    } on StudioError catch (e) {
      draft
        ..keyError = e.message
        ..changed();
      return false;
    }
    try {
      await app.keysReady();
      await app.services.secrets.writeKey(kind, value, url);
    } catch (_) {
      draft
        ..keyError = 'The key could not be stored securely on this device.'
        ..changed();
      return false;
    }
    draft
      ..key.clear()
      ..last4 = _last4(value)
      ..keyOrigin = originOf(url)
      ..keyError = null
      ..replacingKey = false
      ..keyRevision += 1
      ..changed();
    return true;
  }

  /// Keeps the address with its key, as a profile with no model and not in
  /// use, so that a relaunch shows where the key belongs. A model saved before
  /// was tested with another key and goes; the one in use stays while the
  /// server is the same.
  Future<void> _saveKey() async {
    final value = draft.key.text.trim();
    final url = draft.url.text.trim();
    if (value.isEmpty || !await _storeKey(value, url)) return;
    final active = app.settings.activeProvider == kind;
    final saved = app.settings.providers
        .where((p) => p.kind == kind)
        .firstOrNull;
    if (active && saved != null && originOf(saved.baseUrl) == originOf(url)) {
      return;
    }
    await app.saveSettings(
      providers: [
        ..._others,
        ProviderProfile(kind: kind, baseUrl: url, model: ''),
      ],
      activeProvider: active ? () => null : null,
    );
  }

  /// False when the store would not give it up.
  Future<bool> _deleteKey() async {
    try {
      await app.services.secrets.write(secretName(kind), null);
    } catch (_) {
      draft
        ..keyError = 'The key could not be removed from this device.'
        ..changed();
      return false;
    }
    draft
      ..last4 = null
      ..keyOrigin = null
      ..replacingKey = false
      ..keyRevision += 1
      ..changed();
    return true;
  }

  Future<void> _removeKey() async {
    final yes = await confirm(
      context,
      message: 'Remove the ${providerName(kind)} key from this device?',
      action: 'Remove',
    );
    // A local server works without a key, so its model stays.
    if (!yes || !await _deleteKey()) return;
    if (!local) await _forgetSaved();
  }

  Future<void> _removeSaved() async {
    final yes = await confirm(
      context,
      message: draft.last4 == null
          ? 'Remove this saved model?'
          : 'Remove this saved model and its key from this device?',
      action: 'Remove',
    );
    if (!yes) return;
    if (draft.last4 != null && !await _deleteKey()) return;
    await _forgetSaved();
  }

  Future<void> _loadModels() async {
    final url = draft.url.text.trim();
    draft
      ..loading = true
      ..listError = null
      ..models = null
      ..changed();
    final key = await _keyFor(url);
    try {
      final models = await app.studio.listModels(
        kind: kind,
        baseUrl: url,
        apiKey: key,
      );
      // The address moved while the list was on its way.
      if (draft.url.text.trim() == url) {
        draft.models = models;
        if (kind == ProviderKind.claude &&
            draft.model.text.trim().isEmpty &&
            models.any((m) => m.id == claudePreferred)) {
          draft.model.text = claudePreferred;
        }
      }
    } on StudioError catch (e) {
      final why = switch (e.kind) {
        ErrorKind.keyRejected => keyRejectedLine,
        ErrorKind.rateLimited => rateLimitedLine,
        ErrorKind.offline => unreachableLine(hostAndPort(url)),
        _ => 'The model list could not be loaded.',
      };
      draft.listError = '$why Type the model id.';
    }
    draft
      ..loading = false
      ..changed();
  }

  Future<void> _test() async {
    draft.startTest();
    final profile = draft.profile;
    final key = await _keyFor(profile.baseUrl);
    try {
      draft.result = await app.studio.testProvider(
        profile: profile,
        apiKey: key,
      );
    } on StudioError catch (e) {
      draft.testError = e.message;
    }
    draft
      ..testing = false
      ..changed();
  }

  Future<void> _use(ProviderProfile profile) async {
    // A key that was only tried is kept once its model is taken into use.
    final typed = draft.typedKey;
    if (typed.isNotEmpty &&
        profile == draft.profile &&
        !await _storeKey(typed, profile.baseUrl)) {
      return;
    }
    await app.saveSettings(
      providers: [..._others, profile],
      activeProvider: () => kind,
    );
  }

  Future<void> _pick() async {
    final id = await showDialog<String>(
      context: context,
      builder: (context) => _ModelPicker(models: draft.models!),
    );
    if (id == null) return;
    draft.model.text = id;
    draft.changed();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: _fields(context),
    ),
  );

  List<Widget> _fields(BuildContext context) {
    const gap = SizedBox(height: 12);
    final c = context.colors;
    final saved = app.settings.providers
        .where((p) => p.kind == kind)
        .firstOrNull;
    final inUse = app.settings.activeProvider == kind && saved != null;
    final profile = draft.profile;

    String? refused;
    HostClass? host;
    try {
      host = app.studio.hostClass(baseUrl: profile.baseUrl);
    } on StudioError catch (e) {
      refused = e.message;
    }
    final typed = draft.typedKey;
    final keyed = local || draft.keySaved || typed.isNotEmpty;
    final reachable = refused == null && keyed;
    // Edits to the one in use are tested and taken over like a new model.
    final unchanged = inUse && saved == profile;
    // The saved model, unless a newly typed key has just passed in its place.
    final offerSaved =
        saved != null &&
        !inUse &&
        saved.model.isNotEmpty &&
        !(typed.isNotEmpty && draft.passed);
    final line = privacyLine(app.studio, profile);

    final address = [
      TextField(
        key: const ValueKey('address'),
        controller: draft.url,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.url,
        style: context.text.label,
        decoration: const InputDecoration(labelText: 'Address'),
        onChanged: (v) {
          draft
            ..preset = presetFor(v)
            ..models = null
            ..listError = null
            ..changed();
        },
      ),
      const SizedBox(height: 4),
      Semantics(
        liveRegion: true,
        child: Text(
          refused ?? hostClassWords(host!),
          style: context.text.small.copyWith(
            color: refused == null ? c.ink2 : c.sevSevere,
          ),
        ),
      ),
    ];

    final elsewhere = draft.last4 != null && !draft.keySaved;
    final key = [
      if (draft.keySaved && !draft.replacingKey) ...[
        Text('Key saved, ending ${draft.last4}', style: context.text.meta),
        Wrap(
          spacing: 8,
          children: [
            AppButton(
              'Replace key',
              onPressed: () => draft
                ..replacingKey = true
                ..changed(),
            ),
            AppButton('Remove key', onPressed: _removeKey),
          ],
        ),
      ] else ...[
        if (elsewhere) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              draft.keyOrigin == null
                  ? 'A key is saved, but not the address it was entered for. '
                        'Enter it again.'
                  : 'The saved key was entered for '
                        '${hostAndPort(draft.keyOrigin!)}. Enter a key for '
                        'this address.',
              style: context.text.label.copyWith(color: c.ink2),
            ),
          ),
          const SizedBox(height: 8),
        ],
        TextField(
          key: const ValueKey('key'),
          controller: draft.key,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          style: context.text.label,
          // A field's label does not wrap, so "optional" has its own line.
          decoration: const InputDecoration(labelText: 'Key'),
          // An outcome speaks for the key it was run with.
          onChanged: (_) => draft
            ..keyRevision += 1
            ..listError = null
            ..changed(),
          onSubmitted: (_) => _saveKey(),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AppButton(
              'Save key',
              kind: ButtonKind.outlined,
              onPressed: draft.key.text.trim().isEmpty ? null : _saveKey,
            ),
            if (local)
              Text(
                'Optional.',
                style: context.text.label.copyWith(color: c.ink2),
              ),
            if (draft.replacingKey)
              AppButton(
                'Cancel',
                onPressed: () => draft
                  ..key.clear()
                  ..replacingKey = false
                  ..changed(),
              ),
            if (elsewhere) AppButton('Remove key', onPressed: _removeKey),
          ],
        ),
      ],
      if (draft.keyError case final error?)
        Semantics(
          liveRegion: true,
          child: Text(
            error,
            style: context.text.label.copyWith(color: c.sevSevere),
          ),
        ),
    ];

    return [
      Semantics(
        header: true,
        child: Text(providerName(kind), style: context.text.button),
      ),
      gap,
      if (local) ...[
        Text('Preset', style: context.text.label),
        const SizedBox(height: 4),
        Segmented<LocalPreset>(
          options: const {
            LocalPreset.ollama: 'Ollama',
            LocalPreset.mlx: 'MLX',
            LocalPreset.custom: 'Custom',
          },
          value: draft.preset,
          onChanged: (p) {
            draft.preset = p;
            if (p != LocalPreset.custom) {
              draft
                ..url.text = p == LocalPreset.mlx ? mlxUrl : ollamaUrl
                ..models = null
                ..listError = null;
            }
            draft.changed();
          },
        ),
        gap,
        ...address,
        gap,
        ...key,
      ] else ...[
        ...key,
        Disclosure(
          // Rows above it come and go as the key stops or starts matching the
          // address; without this the field being typed in is built anew.
          key: const ValueKey('advanced'),
          title: 'Advanced',
          // A refused address must be in sight to be mended.
          open: draft.advanced || refused != null,
          onToggle: () => draft
            ..advanced = !draft.advanced
            ..changed(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [const SizedBox(height: 8), ...address],
          ),
        ),
      ],
      gap,
      TextField(
        key: const ValueKey('model'),
        controller: draft.model,
        autocorrect: false,
        enableSuggestions: false,
        style: context.text.label,
        decoration: const InputDecoration(labelText: 'Model'),
        onChanged: (_) => draft.changed(),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          AppButton(
            draft.loading ? 'Loading…' : 'Load models',
            kind: ButtonKind.outlined,
            onPressed: reachable && !draft.loading ? _loadModels : null,
          ),
          if (draft.models case final models? when models.isNotEmpty)
            AppButton('Choose from ${models.length}', onPressed: _pick),
          AppButton(
            draft.testing ? 'Testing…' : 'Test',
            kind: ButtonKind.outlined,
            onPressed: reachable && profile.model.isNotEmpty && !draft.testing
                ? _test
                : null,
          ),
        ],
      ),
      if (!keyed && draft.keyError == null)
        Text(
          'Enter your key to load models and test.',
          style: context.text.label.copyWith(color: c.ink2),
        ),
      if (draft.models case final models? when models.isEmpty)
        Text(
          'The server lists no models. Type the model id.',
          style: context.text.label,
        ),
      if (draft.listError case final error?)
        Semantics(
          liveRegion: true,
          child: Text(error, style: context.text.label),
        ),
      if (draft.resultIsCurrent && !draft.testing) ...[
        if (draft.result case final result?)
          _Outcome(ok: result.failure == null, line: testLine(result)),
        if (draft.testError case final error?) _Outcome(ok: false, line: error),
      ],
      gap,
      if (inUse)
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('In use · ${saved.model}', style: context.text.button),
            AppButton(
              'Stop using',
              kind: ButtonKind.outlined,
              onPressed: () => app.saveSettings(activeProvider: () => null),
            ),
          ],
        ),
      if (inUse) const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          // One button per model: the saved one needs no second name.
          if (!unchanged && !(offerSaved && saved == profile))
            AppButton(
              'Use this model',
              kind: ButtonKind.filled,
              onPressed: draft.passed ? () => _use(draft.profile) : null,
            ),
          if (offerSaved)
            AppButton(
              'Use ${saved.model}',
              kind: ButtonKind.outlined,
              onPressed: local || draft.keyOpens(saved.baseUrl)
                  ? () => _use(saved)
                  : null,
            ),
          if (saved != null && !inUse && saved.model.isNotEmpty)
            AppButton('Remove', onPressed: _removeSaved),
        ],
      ),
      if (line != null) ...[
        const SizedBox(height: 8),
        Text(line, style: context.text.label),
        LinkText(
          'What is sent?',
          onTap: () => showDialog<void>(
            context: context,
            builder: (context) => const _Sent(),
          ),
        ),
      ],
      if (local)
        Disclosure(
          title: 'Using a phone or iPad with a model on your computer',
          open: draft.phoneHelp,
          onToggle: () => draft
            ..phoneHelp = !draft.phoneHelp
            ..changed(),
          child: Text(_phoneHelp, style: context.text.label),
        ),
    ];
  }
}

class _Outcome extends StatelessWidget {
  const _Outcome({required this.ok, required this.line});
  final bool ok;
  final String line;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Semantics(
      liveRegion: true,
      container: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Icon(
              ok ? Icons.check : Icons.close,
              size: 20,
              color: ok ? context.colors.accent : context.colors.sevSevere,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(child: Text(line, style: context.text.label)),
        ],
      ),
    ),
  );
}

class _Sent extends StatelessWidget {
  const _Sent();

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
            Text(whatIsSent, style: context.text.body),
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
}

class _ModelPicker extends StatefulWidget {
  const _ModelPicker({required this.models});
  final List<ModelInfo> models;

  @override
  State<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<_ModelPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.toLowerCase();
    final matches = [
      for (final m in widget.models)
        if ('${m.id} ${m.name ?? ''}'.toLowerCase().contains(query)) m,
    ];
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 520),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                autofocus: context.layout.keys,
                autocorrect: false,
                style: context.text.label,
                decoration: const InputDecoration(labelText: 'Search models'),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: matches.length,
                itemBuilder: (context, i) {
                  final m = matches[i];
                  return Tappable(
                    onTap: () => Navigator.pop(context, m.id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Text(
                        m.name == null || m.name == m.id
                            ? m.id
                            : '${m.name} · ${m.id}',
                        style: context.text.label,
                      ),
                    ),
                  );
                },
              ),
            ),
            if (matches.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('No model matches.', style: context.text.label),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: AppButton(
                'Cancel',
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// R23.8: how many replies in one lesson before the teacher asks.
class _ReplyLimit extends StatelessWidget {
  const _ReplyLimit();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final limit = app.settings.replyLimit;
    void set(int? value) => app.saveSettings(replyLimit: () => value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          limit == null
              ? 'Ask before many model replies in one lesson: off'
              : 'Ask before more than $limit model replies in one lesson',
          style: context.text.label,
        ),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (limit != null) ...[
              AppIconButton(
                Icons.remove,
                label: 'Fewer replies',
                onPressed: limit <= 10
                    ? null
                    : () => set((limit - 10).clamp(10, 200)),
              ),
              Text('$limit', style: context.text.meta),
              AppIconButton(
                Icons.add,
                label: 'More replies',
                onPressed: limit >= 200
                    ? null
                    : () => set((limit + 10).clamp(10, 200)),
              ),
            ],
            AppButton(
              limit == null ? 'Turn on' : 'Off',
              onPressed: () => set(limit == null ? 40 : null),
            ),
          ],
        ),
      ],
    );
  }
}
