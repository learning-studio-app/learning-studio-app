import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/teacher_line.dart';
import 'turns.dart';
import 'voice_widgets.dart';

const replyFieldKey = ValueKey('reply field');
const replyHint = 'Reply or ask…';

/// Where the whole hint would be cut.
const shortReplyHint = 'Reply…';

/// "Reply or ask…" (UX §5.4). The draft belongs to the page, not the widget.
class ReplyField extends StatefulWidget {
  const ReplyField({
    super.key,
    required this.study,
    this.maxLines = 5,
    this.shortHint = false,
    this.talk = false,
  });

  /// Carries the Talk control while it is empty, as on a phone.
  final bool talk;
  final StudyController study;
  final int maxLines;
  final bool shortHint;

  @override
  State<ReplyField> createState() => _ReplyFieldState();
}

class _ReplyFieldState extends State<ReplyField> {
  final _text = TextEditingController();

  StudyController get study => widget.study;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = study.askState;
    if (_text.text != state.draft) {
      _text.value = TextEditingValue(
        text: state.draft,
        selection: TextSelection.collapsed(offset: state.draft.length),
      );
    }
    final keys = context.layout.keys;
    final canSend = state.draft.trim().isNotEmpty && !state.sending;
    return CallbackShortcuts(
      bindings: {
        if (keys) const SingleActivator(LogicalKeyboardKey.enter): study.send,
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            study.send,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): study.send,
      },
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Reply',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Keyed field below: queued rows come and go above it.
            if (study.turns.queued.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 104),
                child: SingleChildScrollView(
                  reverse: true,
                  child: Column(
                    children: [
                      for (final turn in study.turns.queued)
                        _Queued(study: study, turn: turn),
                    ],
                  ),
                ),
              ),
            TextField(
              key: replyFieldKey,
              controller: _text,
              focusNode: study.replyFocus,
              minLines: 1,
              maxLines: widget.maxLines,
              maxLength: 4000,
              autocorrect: false,
              enableSuggestions: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              textInputAction: TextInputAction.send,
              style: voiceStyle(context),
              decoration: InputDecoration(
                isDense: true,
                // **Stop** takes room of its own, so the hint is shorter.
                hintText: study.turns.speaking || widget.shortHint
                    ? shortReplyHint
                    : replyHint,
                hintMaxLines: 1,
                counterText: '',
                constraints: const BoxConstraints(minHeight: 48),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 13,
                ),
                suffixIconConstraints: const BoxConstraints(
                  minWidth: 48,
                  minHeight: 48,
                ),
                suffixIcon: study.turns.speaking
                    ? AppIconButton(
                        Icons.stop,
                        label: 'Stop',
                        color: context.colors.accent,
                        onPressed: study.turns.stop,
                      )
                    : state.draft.isEmpty
                    ? widget.talk
                          ? TalkButton(study: study)
                          : null
                    : AppIconButton(
                        Icons.arrow_upward,
                        label: 'Send',
                        color: context.colors.accent,
                        onPressed: canSend ? study.send : null,
                      ),
              ),
              onEditingComplete: () {},
              onSubmitted: (_) => study.send(),
              onChanged: study.setDraft,
            ),
          ],
        ),
      ),
    );
  }
}

/// A message waiting for the teacher to finish (UX §5.4).
class _Queued extends StatelessWidget {
  const _Queued({required this.study, required this.turn});
  final StudyController study;
  final Turn turn;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          turn.asked!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          semanticsLabel: 'Queued: ${turn.asked!}',
          style: voiceStyle(context).copyWith(color: context.colors.ink3),
        ),
      ),
      AppIconButton(
        Icons.close,
        label: 'Withdraw queued message',
        onPressed: () => study.turns.withdraw(turn),
      ),
    ],
  );
}
