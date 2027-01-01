import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/teacher_line.dart';

const replyFieldKey = ValueKey('reply field');

/// "Reply or ask…" (UX §5.4). The draft belongs to the page, not the widget.
class ReplyField extends StatefulWidget {
  const ReplyField({super.key, required this.study, this.maxLines = 5});
  final StudyController study;
  final int maxLines;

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
        child: TextField(
          key: replyFieldKey,
          controller: _text,
          focusNode: study.replyFocus,
          minLines: 1,
          maxLines: widget.maxLines,
          maxLength: 4000,
          textInputAction: TextInputAction.send,
          style: voiceStyle(context),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Reply or ask…',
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
            suffixIcon: state.draft.isEmpty
                ? null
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
      ),
    );
  }
}
