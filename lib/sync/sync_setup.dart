/// Setting up GitHub (R31.2–R31.5, R31.9). With a token: make the repository,
/// paste a token limited to it, pick it. With the app's own sign-in, once
/// there is one: sign in, pick. The token is written only to the secure store.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../knowledge/page.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import 'sync_controller.dart';
import 'sync_widgets.dart';

const publicRefused =
    'This repository is public, so anyone could read your answers and notes. '
    'Make it private on GitHub, or pick another.';

const _tokenSteps = [
  "Open GitHub's new token page (a fine-grained token).",
  'Under "Repository access" choose "Only select repositories" and pick your '
      'one private repository.',
  'Under "Permissions", set "Contents" to "Read and write".',
  'Generate the token, copy it and paste it here.',
];

enum _Step { create, signIn, pick, both, done }

class SyncSetupScreen extends StatefulWidget {
  const SyncSetupScreen({super.key, this.movingFrom, this.again = false});

  /// **Move to another place**: what is in use now.
  final String? movingFrom;

  /// **Sign in again**: only the token is asked for.
  final bool again;

  static Future<void> open(BuildContext context, {String? movingFrom}) =>
      openScreen<void>(context, SyncSetupScreen(movingFrom: movingFrom));

  static Future<void> signInAgain(BuildContext context) =>
      openScreen<void>(context, const SyncSetupScreen(again: true));

  @override
  State<SyncSetupScreen> createState() => _SyncSetupScreenState();
}

class _SyncSetupScreenState extends State<SyncSetupScreen> {
  late final AppController _app = AppScope.of(context);
  late final SyncInfo _info = _app.studio.syncInfo();
  late _Step _step = widget.again || _info.deviceSignIn
      ? _Step.signIn
      : _Step.create;

  final _typed = TextEditingController();
  final _name = TextEditingController();
  late bool _useToken = !_info.deviceSignIn;
  String? _token;
  DeviceCode? _code;
  Timer? _poll;
  List<SyncRepository>? _repos;
  String? _picked;
  SyncResult? _both;
  String? _said;
  bool _busy = false;
  AppLifecycleListener? _returns;

  @override
  void initState() {
    super.initState();
    // Back from GitHub in the browser: the new repository is there to find.
    _returns = AppLifecycleListener(
      onResume: () {
        if (_step == _Step.pick) unawaited(_list());
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_step == _Step.signIn && !_useToken && _code == null) {
      unawaited(_askCode());
    }
  }

  @override
  void dispose() {
    _returns?.dispose();
    _poll?.cancel();
    _typed.dispose();
    _name.dispose();
    super.dispose();
  }

  void _go(_Step step) => setState(() {
    _step = step;
    _said = null;
  });

  Future<void> _open(String url) => _app.services.openUrl(url);

  Future<void> _askCode() async {
    try {
      final code = await _app.studio.syncDeviceCode();
      if (!mounted) return;
      setState(() => _code = code);
      _poll = Timer.periodic(Duration(seconds: code.intervalSeconds), (
        t,
      ) async {
        String? token;
        try {
          token = await _app.studio.syncDeviceToken(
            deviceCode: code.deviceCode,
          );
        } on StudioError {
          t.cancel();
          if (mounted) setState(() => _said = 'That code no longer works.');
          return;
        }
        if (token == null || !t.isActive || !mounted) return;
        t.cancel();
        await _signedIn(token);
      });
    } on StudioError {
      if (mounted) {
        setState(() {
          _useToken = true;
          _said = "Can't reach GitHub. You can paste a token instead.";
        });
      }
    }
  }

  Future<void> _signedIn(String token) async {
    _token = token;
    if (!widget.again) {
      _go(_Step.pick);
      await _list();
      return;
    }
    try {
      await _app.services.secrets.write(syncTokenName, token);
    } catch (_) {
      if (mounted) setState(() => _said = noSecureStore);
      return;
    }
    await _app.sync.run();
    if (mounted) await Navigator.of(context).maybePop();
  }

  Future<void> _list() async {
    setState(() => _busy = true);
    try {
      final repos = await _app.studio.syncRepositories(token: _token!);
      if (!mounted) return;
      setState(() {
        _repos = repos;
        _said = null;
      });
    } on StudioError {
      if (mounted) {
        setState(
          () => _said =
              "GitHub couldn't be asked for your repositories. Check the token "
              "and that you're online.",
        );
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Keeps the token first, so that a connection is never made that the
  /// device can't use again; puts the old one back if nothing was set up.
  Future<void> _connect(
    String repository, {
    FirstSync? first,
    String? exportPath,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _said = null;
    });
    final secrets = _app.services.secrets;
    final String? before;
    try {
      before = await secrets.read(syncTokenName);
      await secrets.write(syncTokenName, _token);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _said = noSecureStore;
        });
      }
      return;
    }
    SyncResult? result;
    try {
      result = await _app.studio.syncSetup(
        repository: repository,
        token: _token!,
        first: first,
        exportPath: exportPath,
      );
    } on StudioError {
      result = null;
    }
    final done = result?.outcome == SyncOutcome.inStep;
    if (done) {
      await _app.sync.take(result!);
      unawaited(_app.sync.moveFiles());
    } else {
      try {
        await secrets.write(syncTokenName, before);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _picked = repository;
      if (done) {
        _step = _Step.done;
      } else if (result?.outcome == SyncOutcome.needsChoice) {
        _both = result;
        _step = _Step.both;
      } else {
        _said = _refusal(result);
      }
    });
  }

  String _refusal(SyncResult? result) => switch (result?.outcome) {
    SyncOutcome.offline =>
      "Can't reach GitHub. Try again when you're online. Nothing was changed.",
    SyncOutcome.checkFailed =>
      "GitHub couldn't be asked whether this repository is private, so nothing "
          'was sent. Try again.',
    SyncOutcome.notForLearning =>
      'This repository holds other things. Pick an empty one, or one that '
          'holds your learning.',
    SyncOutcome.problem => switch (result!.status.problem) {
      SyncProblem.repositoryPublic => publicRefused,
      SyncProblem.signInEnded => "GitHub didn't accept that token.",
      SyncProblem.repositoryMissing =>
        "That repository can't be found. Check that the token can see it.",
      SyncProblem.placeFull => 'GitHub is full. Nothing was sent.',
      null => "That didn't work. Nothing was changed. Try again.",
    },
    _ => "That didn't work. Nothing was changed. Try again.",
  };

  Future<void> _usePlace() async {
    final yes = await confirm(
      context,
      message:
          "First you save a copy of this device's data to keep. Then it is "
          'replaced by what is in GitHub.',
      action: 'Save a copy and use GitHub',
    );
    if (!yes) return;
    // The learner's own copy comes before anything is replaced.
    final String path;
    try {
      final kept = await _app.services.files.export(
        (path) => _app.studio.exportData(path: path),
      );
      if (!kept) return;
      path = await _app.services.files.backupPath();
    } catch (_) {
      if (mounted) {
        setState(() => _said = 'The copy was not saved. Nothing was changed.');
      }
      return;
    }
    await _connect(_picked!, first: FirstSync.usePlace, exportPath: path);
  }

  Future<void> _useDevice() async {
    final yes = await confirm(
      context,
      message:
          'GitHub will hold what is on this device. What it holds now stays in '
          'its history.',
      action: 'Use this device',
    );
    if (yes) await _connect(_picked!, first: FirstSync.useDevice);
  }

  @override
  Widget build(BuildContext context) {
    final said = _said;
    return KnowledgePage(
      title: widget.movingFrom != null
          ? 'Move to another place'
          : widget.again
          ? 'Sign in again'
          : 'A private GitHub repository',
      children: [
        if (widget.movingFrom case final old?
            when _step != _Step.done && _step != _Step.both) ...[
          Text(
            'What is in $old stays there; delete it on GitHub to remove it.',
            style: context.text.small.copyWith(color: context.colors.ink2),
          ),
          const SizedBox(height: 12),
        ],
        ...switch (_step) {
          _Step.create => _create(context),
          _Step.signIn => _signIn(context),
          _Step.pick => _pick(context),
          _Step.both => _bothSides(context),
          _Step.done => _done(context),
        },
        if (said != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(said, style: context.text.label),
          ),
        ],
      ],
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Semantics(
      header: true,
      child: Text(text, style: context.text.heading),
    ),
  );

  Widget _wide(
    String label,
    VoidCallback? onPressed, {
    ButtonKind kind = ButtonKind.outlined,
  }) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Align(
      alignment: Alignment.centerLeft,
      child: AppButton(label, kind: kind, onPressed: onPressed),
    ),
  );

  List<Widget> _create(BuildContext context) => [
    _heading('Step 1 of 3 · Make a private repository'),
    Text(
      "GitHub's page opens with the name my-learning and Private already "
      'chosen. Press Create there, then come back.',
      style: context.text.body,
    ),
    _wide(
      'Create it on GitHub',
      () => unawaited(_open(_info.newRepositoryUrl)),
      kind: ButtonKind.filled,
    ),
    _wide("I've made it, or have one already", () => _go(_Step.signIn)),
  ];

  List<Widget> _signIn(BuildContext context) {
    final text = context.text;
    final code = _code;
    if (!_useToken) {
      return [
        _heading('Sign in to GitHub'),
        if (code != null) ...[
          Semantics(
            label: 'Code ${code.userCode.split('').join(' ')}',
            excludeSemantics: true,
            child: Text(
              code.userCode,
              style: text.code.copyWith(fontSize: 32, height: 1.4),
            ),
          ),
          _wide('Copy code and open GitHub', () async {
            await Clipboard.setData(ClipboardData(text: code.userCode));
            await _open(code.verificationUrl);
          }, kind: ButtonKind.filled),
          const SizedBox(height: 12),
          Text('Waiting for you to finish in the browser…', style: text.label),
        ],
        _wide('Use a token instead', () {
          _poll?.cancel();
          setState(() => _useToken = true);
        }, kind: ButtonKind.text),
      ];
    }
    return [
      _heading(
        widget.again
            ? 'Paste a new token'
            : _info.deviceSignIn
            ? 'Paste a token'
            : 'Step 2 of 3 · Paste a token',
      ),
      for (final (i, line) in _tokenSteps.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('${i + 1}. $line', style: text.label),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: LinkText(
          "Open GitHub's token page",
          onTap: () => unawaited(_open(_info.tokenUrl)),
        ),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _typed,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        style: text.label,
        decoration: const InputDecoration(labelText: 'Token'),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 4),
      Text(
        "It is kept only in this device's secure store.",
        style: text.small.copyWith(color: context.colors.ink2),
      ),
      _wide(
        'Continue',
        _typed.text.trim().isEmpty
            ? null
            : () => unawaited(_signedIn(_typed.text.trim())),
        kind: ButtonKind.filled,
      ),
    ];
  }

  List<Widget> _pick(BuildContext context) {
    final text = context.text;
    final repos = _repos;
    return [
      _heading(
        _info.deviceSignIn
            ? 'Which repository?'
            : 'Step 3 of 3 · Which repository?',
      ),
      if (_busy) Text('Asking GitHub…', style: text.label),
      for (final repo in repos ?? const <SyncRepository>[])
        Tappable(
          onTap: repo.private
              ? () => unawaited(_connect(repo.name))
              : () => setState(() => _said = publicRefused),
          label: repo.private ? null : '${repo.name}, public, cannot be used',
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    repo.name,
                    style: repo.private
                        ? text.label
                        : text.label.copyWith(
                            color: context.colors.ink3,
                            decoration: TextDecoration.lineThrough,
                          ),
                  ),
                ),
                Text(
                  repo.private ? 'Use ›' : 'public',
                  style: text.small.copyWith(
                    color: repo.private
                        ? context.colors.accent
                        : context.colors.ink2,
                  ),
                ),
              ],
            ),
          ),
        ),
      if (repos != null && repos.isEmpty)
        Text('The token can see no repository yet.', style: text.label),
      const SizedBox(height: 12),
      TextField(
        controller: _name,
        autocorrect: false,
        style: text.label,
        decoration: const InputDecoration(
          labelText: 'Or type it',
          hintText: 'owner/name',
        ),
        onChanged: (_) => setState(() {}),
      ),
      _wide(
        'Use this one',
        _name.text.contains('/') && !_busy
            ? () => unawaited(_connect(_name.text.trim()))
            : null,
      ),
      _wide(
        'Create one for me',
        () => unawaited(_open(_info.newRepositoryUrl)),
        kind: ButtonKind.text,
      ),
      _wide(
        'Look again',
        _busy ? null : () => unawaited(_list()),
        kind: ButtonKind.text,
      ),
    ];
  }

  String _side(String where, SyncSide side) {
    final used = side.lastUsedMs;
    return '$where has ${plural(side.lessons, 'lesson')}, '
        '${plural(side.topics, 'topic')} and ${plural(side.notes, 'note')}'
        '${used == null ? '' : ', last used on ${date(DateTime.fromMillisecondsSinceEpoch(used.toInt()).toIso8601String())}'}.';
  }

  List<Widget> _bothSides(BuildContext context) {
    final text = context.text;
    final both = _both!;
    return [
      _heading('Both have something'),
      if (both.device case final side?)
        Text(_side('This device', side), style: text.body),
      if (both.place case final side?)
        Text(_side('GitHub', side), style: text.body),
      const SizedBox(height: 8),
      _wide(
        'Join them',
        _busy
            ? null
            : () => unawaited(_connect(_picked!, first: FirstSync.join)),
        kind: ButtonKind.filled,
      ),
      _wide('Use what is in GitHub', _busy ? null : _usePlace),
      _wide('Use what is on this device', _busy ? null : _useDevice),
      const SizedBox(height: 12),
      Text(
        'Joining keeps everything from both. Nothing is thrown away.',
        style: text.label,
      ),
    ];
  }

  List<Widget> _done(BuildContext context) => [
    ListenableBuilder(
      listenable: _app,
      builder: (context, _) => _app.sync.allInStep
          ? _heading('Done. In step with GitHub.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _heading('Done. Connected to GitHub.'),
                const SyncStatusLine(here: true),
              ],
            ),
    ),
    Text(_picked ?? '', style: context.text.label),
    _wide('Back to Today', () {
      Navigator.of(context).popUntil((route) => route.isFirst);
      _app.go(Screen.today);
    }, kind: ButtonKind.filled),
  ];
}
