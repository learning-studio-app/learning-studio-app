import 'dart:async';

import '../flutter_test_config.dart' show loadAppFonts;
import 'engine_binding.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  EngineBinding();
  await loadAppFonts();
  await testMain();
}
