import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _load(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final file in files) {
    loader.addFont(
      File(file).readAsBytes().then((b) => ByteData.sublistView(b)),
    );
  }
  await loader.load();
}

Future<void> loadAppFonts() async {
  await _load('Noto Serif', [
    'assets/fonts/NotoSerif.ttf',
    'assets/fonts/NotoSerif-Italic.ttf',
  ]);
  await _load('STIX Two Math', ['assets/fonts/STIXTwoMath-Regular.ttf']);
  await _load('JuliaMono', [
    'assets/fonts/JuliaMono-Regular.ttf',
    'assets/fonts/JuliaMono-Bold.ttf',
  ]);
  await _load('IBM Plex Sans', ['assets/fonts/IBMPlexSans.ttf']);
  final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
  final icons = File(
    '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) await _load('MaterialIcons', [icons.path]);
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  EditableText.debugDeterministicCursor = true;
  await loadAppFonts();
  await testMain();
}
