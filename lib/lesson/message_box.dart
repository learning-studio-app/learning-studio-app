import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/markdown/maths.dart';
import '../widgets/teacher_line.dart';
import 'teacher_host.dart';
import 'voice_widgets.dart';

const replyFieldKey = ValueKey('reply field');
const messageBoxKey = ValueKey('message box');
const replyHint = 'Ask or reply…';

const _limit = 4000;

/// A key can arrive before the platform's text for the keys typed just before
/// it: Enter waits this long for the words.
const lateWords = Duration(milliseconds: 150);

/// The one place the learner writes, or talks (UX §6.2). The draft belongs to
/// the lesson or the paper, not the widget.
class MessageBox extends StatefulWidget {
  const MessageBox({
    super.key,
    required this.study,
    this.maxLines = 6,
    this.attached,
  });

  final TeacherHost study;
  final int maxLines;

  /// What the message is about, above its words.
  final Widget? attached;

  @override
  State<MessageBox> createState() => _MessageBoxState();
}

class _MessageBoxState extends State<MessageBox> {
  final _text = TextEditingController();

  TeacherHost get study => widget.study;

  Timer? _entered;

  /// Sends once the last words have come in; one send however often asked.
  void _send() => _entered ??= Timer(lateWords, () {
    _entered = null;
    study.send();
  });

  @override
  void initState() {
    super.initState();
    study.replyFocus.addListener(_focused);
    study.app.composers.add(context);
  }

  void _focused() {
    if (!mounted) return;
    // R9.1: where the learner asks from is where the typing began.
    if (study.replyFocus.hasFocus) study.pinReply();
    setState(() {});
  }

  @override
  void dispose() {
    study.replyFocus.removeListener(_focused);
    study.app.composers.remove(context);
    _entered?.cancel();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final draft = study.draft;
    if (_text.text != draft) {
      _text.value = TextEditingValue(
        text: draft,
        selection: TextSelection.collapsed(offset: draft.length),
      );
    }
    final c = context.colors;
    final keys = context.layout.keys;
    final canSend = draft.trim().isNotEmpty && !study.sending;
    final speaking = study.speaking;
    final voice = study.app.services.speech.canSpeak;
    final focused = study.replyFocus.hasFocus;
    final style = voiceStyle(context);
    final tight = context.layout.compact && context.layout.largeText;
    final time = study.mediaTimeS;
    return CallbackShortcuts(
      bindings: {
        if (keys) const SingleActivator(LogicalKeyboardKey.enter): _send,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _send,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _send,
      },
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Reply',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: study.focusReply,
          child: Container(
            key: messageBoxKey,
            constraints: const BoxConstraints(minHeight: 48),
            // The focused border is wider; the words do not move for it.
            padding: EdgeInsets.all(focused ? 0 : 1),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: focused ? c.accent : c.ruleStrong,
                width: focused ? 2 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (voice) VoiceRow(study: study, wordsBelow: draft.isNotEmpty),
                // Keyed: the rows above come and go.
                Row(
                  key: const ValueKey('box row'),
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // R9.1: where in the clip the question is from.
                          if (time != null)
                            Text(
                              'About the clip · ${timecode(time)}',
                              style: context.text.small,
                            ),
                          if (study.figureAbout case final about?)
                            _About(about, onRemove: study.dropAbout),
                          // Always there, so that the field never moves.
                          widget.attached ?? const SizedBox.shrink(),
                          _Heard(
                            key: const ValueKey('field'),
                            study: study,
                            show: voice && draft.isEmpty,
                            style: style,
                            builder: (heard) => TextField(
                              key: replyFieldKey,
                              controller: _text,
                              focusNode: study.replyFocus,
                              minLines: 1,
                              maxLines: tight
                                  ? math.min(2, widget.maxLines)
                                  : widget.maxLines,
                              maxLength: _limit,
                              autocorrect: false,
                              enableSuggestions: false,
                              smartDashesType: SmartDashesType.disabled,
                              smartQuotesType: SmartQuotesType.disabled,
                              textInputAction: TextInputAction.send,
                              style: style,
                              // A full target on its own, inside the
                              // box's border.
                              decoration: InputDecoration(
                                isDense: true,
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: EdgeInsets.symmetric(
                                  vertical: tight ? 4 : 13,
                                ),
                                constraints: const BoxConstraints(
                                  minHeight: 48,
                                ),
                                hintText: heard ? '' : replyHint,
                                hintStyle: style.copyWith(color: c.ink3),
                                hintMaxLines: 1,
                                counterText: '',
                              ),
                              onEditingComplete: () {},
                              onSubmitted: (_) => _send(),
                              onChanged: study.setDraft,
                            ),
                          ),
                          if (draft.length >= 3800)
                            Text(
                              '${draft.length} of $_limit',
                              textAlign: TextAlign.end,
                              style: context.text.small,
                            ),
                        ],
                      ),
                    ),
                    if (voice) TalkButton(study: study),
                    _Round(
                      label: speaking ? 'Stop' : 'Send',
                      icon: speaking
                          ? Icons.stop_rounded
                          : Icons.arrow_upward_rounded,
                      onPressed: speaking
                          ? study.stop
                          : canSend
                          ? study.send
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The field, with what is being heard written in it while it is empty.
class _Heard extends StatelessWidget {
  const _Heard({
    super.key,
    required this.study,
    required this.show,
    required this.style,
    required this.builder,
  });

  final TeacherHost study;
  final bool show;
  final TextStyle style;
  final Widget Function(bool heard) builder;

  @override
  Widget build(BuildContext context) {
    // The same widgets whether shown or not: if the field moved in the tree when
    // the first letter arrives, it would lose the keyboard.
    return ListenableBuilder(
      listenable: study.voice,
      builder: (context, _) {
        final words = show ? heardWords(study.voice) : '';
        return Stack(
          children: [
            builder(words.isNotEmpty),
            if (words.isNotEmpty)
              Positioned.fill(
                child: IgnorePointer(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: HeardWords(words, style: style),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Send and Stop: a filled 32 circle on a 48 target.
class _Round extends StatelessWidget {
  const _Round({required this.label, required this.icon, this.onPressed});
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tappable(
      onTap: onPressed,
      label: label,
      tooltip: label,
      radius: 24,
      alignment: Alignment.center,
      child: Opacity(
        opacity: onPressed == null ? .4 : 1,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: c.ink, shape: BoxShape.circle),
          child: Icon(icon, size: 20, color: c.paper),
        ),
      ),
    );
  }
}

/// What the next message is about, with a way to take it off.
class _About extends StatelessWidget {
  const _About(this.about, {required this.onRemove});
  final String about;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          'About: ${plainLabel(context, about)}',
          style: context.text.small,
        ),
      ),
      AppIconButton(Icons.close, label: 'Remove', onPressed: onRemove),
    ],
  );
}
