import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/types.dart';
import '../theme/theme.dart';
import 'app_controller.dart';
import 'layout.dart';
import 'shell.dart';
import 'window_controls.dart';

class LearningStudioApp extends StatefulWidget {
  const LearningStudioApp({super.key, required this.controller});
  final AppController controller;

  @override
  State<LearningStudioApp> createState() => _LearningStudioAppState();
}

class _LearningStudioAppState extends State<LearningStudioApp> {
  late final AppLifecycleListener _lifecycle;
  bool _keySeen = false;

  AppController get app => widget.controller;

  static bool get _desktop => const {
    TargetPlatform.linux,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  }.contains(defaultTargetPlatform);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onInactive: () => app.study?.leave(),
      onPause: () => app.study?.leave(),
      onHide: () => unawaited(app.sync.run()),
      onResume: () => unawaited(app.sync.recheck()),
    );
    HardwareKeyboard.instance.addHandler(_watchKeys);
  }

  bool _watchKeys(KeyEvent event) {
    final real =
        event.logicalKey.keyId < 0x100000000 ||
        event.logicalKey == LogicalKeyboardKey.tab;
    if (!_keySeen && real && !_desktop && !_editing) {
      setState(() => _keySeen = true);
    }
    return false;
  }

  bool get _editing =>
      FocusManager.instance.primaryFocus?.context?.widget is EditableText;

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_watchKeys);
    _lifecycle.dispose();
    app.sync.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) => AppScope(
      controller: app,
      child: MaterialApp(
        title: 'Learning Studio',
        debugShowCheckedModeBanner: false,
        navigatorKey: app.navigatorKey,
        scaffoldMessengerKey: app.messengerKey,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: switch (app.settings.theme) {
          ThemeChoice.system => ThemeMode.system,
          ThemeChoice.light => ThemeMode.light,
          ThemeChoice.dark => ThemeMode.dark,
        },
        builder: (context, child) {
          final media = MediaQuery.of(context);
          return LayoutScope(
            info: LayoutInfo(
              size: media.size,
              pointer:
                  _desktop ||
                  RendererBinding.instance.mouseTracker.mouseIsConnected,
              keys: _desktop || _keySeen,
              textScale: media.textScaler.scale(14) / 14,
              reduceMotion: media.disableAnimations,
              readingStep: app.settings.readingSize,
            ),
            child: WindowControlsInset(child: child!),
          );
        },
        home: const AppShell(),
      ),
    ),
  );
}
