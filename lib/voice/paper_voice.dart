part of 'voice_session.dart';

const _paperHint =
    "That doesn't apply here. Say next, back, repeat or read "
    'the page.';

/// A spoken conversation beside a paper (R29.12): `next` and `back` turn
/// pages, `read the page` reads it, and anything else is a message.
class PaperVoice extends VoiceSession {
  PaperVoice(this.chat) : super(chat.app, chat);

  final PaperChat chat;
  PaperController get paper => chat.paper;

  /// The teacher's messages already said, or there before the session.
  final Set<String> _heardOf = {};
  bool _caughtUp = false;

  @override
  bool get _onScreen => app.paper == paper && app.route.screen == Screen.paper;

  @override
  bool get _turnRunning => chat.speaking || chat.sending;

  @override
  void _starting() => _caughtUp = false;

  @override
  void _look() {
    if (!_onScreen) {
      if (_live || _dictating) {
        end('Voice ended when you left the paper.');
      } else {
        _hush();
        state = VoiceState.idle;
        _changed();
      }
      return;
    }
    if (!_caughtUp) {
      _caughtUp = true;
      _heardOf.addAll(chat.thread.map((m) => m.msgId));
    }
    final lines = <String>[];
    for (final m in chat.thread) {
      if (!_heardOf.add(m.msgId)) continue;
      if (m.role != MessageRole.teacher) continue;
      lines.addAll(spokenForm(m.textMd));
    }
    if (lines.isNotEmpty && (_live || _settings.readAloud && canRead)) {
      _say(lines);
    } else if (_live &&
        state == VoiceState.thinking &&
        !_draining &&
        !_sending &&
        _pending == null &&
        !_turnRunning) {
      _listen(afterTeacher: true);
    }
  }

  @override
  void _utterance(String text) {
    final command = matchCommand(text);
    final plain = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
    if (command == null && plain != 'back') return _hold(text);
    _acknowledge(plain);
    unawaited(_run(command, plain));
  }

  Future<void> _run(VoiceCommand? command, String plain) async {
    final session = _session;
    var applied = true;
    switch (command) {
      case null || VoiceCommand.next:
        final to = paper.page + (command == null ? -1 : 1);
        applied = to >= 1 && to <= (paper.pageCount ?? 0);
        if (applied) paper.goToPage(to);
      case VoiceCommand.repeat:
        _say(_last);
      case VoiceCommand.readThePage:
        final page = await chat.pageWords();
        if (session != _session || _disposed) return;
        _say(
          page == null
              ? const ["This page is a picture of text, so I can't read it."]
              : spokenForm(page),
        );
      case VoiceCommand.stop:
        break;
      case VoiceCommand.pause:
        pause();
      default:
        applied = false;
    }
    if (!applied) _say(const [_paperHint], teacher: false);
    _observe();
  }

  @override
  Future<void> _deliver(String message) => chat.sendSpoken(message);

  @override
  void _keepAsDraft(String message) =>
      chat.setDraft('${chat.draft.trim()} $message'.trim());

  @override
  void _intoDraft(String text) => _keepAsDraft(_cut(text, 4000));
}
