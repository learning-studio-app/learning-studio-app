import 'package:flutter/widgets.dart';

import '../app/app_controller.dart';
import '../voice/voice_session.dart';

/// What the message box, the Talk control and the Ask bar stand on: a lesson's
/// controller, or a paper's conversation (R29.12).
abstract interface class TeacherHost implements Listenable {
  AppController get app;
  VoiceSession get voice;

  FocusNode get replyFocus;
  String get draft;
  bool get sending;

  /// Where in a clip the question is from.
  double? get mediaTimeS;

  /// A reply is streaming, so **Stop** is offered.
  bool get speaking;

  /// The sheet is over the page.
  bool get askOpen;
  bool get unread;

  /// What the resting **Ask** bar says.
  String get askLabel;

  /// Where a message goes, while a model reads it.
  String? get modelPrivacyLine;

  void setDraft(String draft);

  /// R33: the figure or demo setting the next message is about, if any.
  String? get figureAbout;

  /// **Ask about this**: attach [about] to the next message and open the box.
  void askAbout(String about);
  void dropAbout();
  Future<void> send();
  void stop();
  void pinReply();
  void focusReply();
  void openAsk();
  void openPanel();
}
