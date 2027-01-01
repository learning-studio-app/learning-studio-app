import 'package:flutter/foundation.dart';

import 'speech_io.dart';

/// Where the learner's voice is turned into text, for the sheet before first
/// use and for Settings (R27.2, UX §6.6.8). Empty when it never is.
String voicePrivacyLine(Recognition recognition) {
  final maker = switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => 'Apple',
    TargetPlatform.windows => 'Microsoft',
    _ => 'Google',
  };
  return switch (recognition) {
    Recognition.none => '',
    Recognition.onDevice =>
      'Your voice is turned into text on this device. No recording is kept.',
    Recognition.service =>
      "Your voice is turned into text by this device's speech service, which "
          'may send audio to $maker. Learning Studio keeps no recording.',
  };
}
