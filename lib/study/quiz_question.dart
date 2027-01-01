import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../lesson/knowledge_lines.dart';
import '../src/rust/api/types.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/inline.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import 'study_controller.dart';

const _letters = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H'];

class ConfidencePicker extends StatelessWidget {
  const ConfidencePicker({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final Confidence? value;
  final ValueChanged<Confidence>? onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text('How sure are you?', style: context.text.label),
      if (context.inPanel)
        Wrap(
          spacing: 8,
          children: [
            for (final MapEntry(:key, value: label) in _options.entries)
              _ConfidenceChip(
                label,
                selected: value == key,
                onTap: onChanged == null ? null : () => onChanged!(key),
              ),
          ],
        )
      else
        Segmented<Confidence>(
          options: _options,
          value: value,
          onChanged: onChanged,
        ),
    ],
  );

  static const _options = {
    Confidence.low: 'Low',
    Confidence.medium: 'Medium',
    Confidence.high: 'High',
  };
}

/// A small pill on a full target, for the panel.
class _ConfidenceChip extends StatelessWidget {
  const _ConfidenceChip(this.label, {required this.selected, this.onTap});
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tappable(
      onTap: onTap,
      label: label,
      checked: selected,
      inGroup: true,
      minWidth: 48,
      minHeight: 48,
      alignment: Alignment.center,
      radius: 16,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? c.accentTint : null,
          border: Border.all(color: selected ? c.accent : c.ruleStrong),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(label, style: context.text.label),
      ),
    );
  }
}

const followUpLine = 'One more, because of that answer.';

/// The state one question component needs from its host.
class QuizQuestion extends StatelessWidget {
  const QuizQuestion({
    super.key,
    required this.study,
    required this.quiz,
    this.number = 1,
    this.total = 1,
    this.heading,
  });

  final StudyController study;
  final QuizView quiz;
  final int number;
  final int total;

  /// Replaces "Check i of n".
  final String? heading;

  @override
  Widget build(BuildContext context) {
    final state = study.quizState(quiz);
    final closed = state.retrying ? const <String>[] : state.closed;
    final card = QuizCard(
      // U6: asked before the result is shown.
      pending: state.certainty == null
          ? null
          : CertaintyAsk(study: study, quiz: quiz, line: state.certainty!),
      quiz: quiz,
      state: state,
      heading: heading ?? 'Check $number of $total',
      changed: study.notify,
      onCheck: () => study.check(quiz),
      onRetry: () => study.retry(quiz),
      // With a model the reasoning goes to it; without one, to the course.
      reasoning: !study.turns.on
          ? null
          : state.followedUp
          ? LinkText('In the conversation', onTap: study.openPanel)
          : state.telling
          ? _Telling(study: study, quiz: quiz, state: state)
          : AppButton(
              'Tell me your reasoning',
              onPressed: () {
                state.telling = true;
                study.notify();
              },
            ),
    );
    final more =
        quiz.followUp && quiz.last == null ||
        study.followUps.contains(quiz.quizId);
    // S2, C2, C3, M1 or M2, once the result is there.
    final note = state.verdictFor(quiz) == null ? null : state.note;
    final bridge = state.verdictFor(quiz) == null ? null : state.bridge;
    if (closed.isEmpty && !more && note == null && bridge == null) return card;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (more) ...[
          Semantics(
            liveRegion: true,
            child: const TeacherLineView(followUpLine),
          ),
          const SizedBox(height: 12),
        ],
        card,
        if (note != null) ...[
          const SizedBox(height: 12),
          KnowledgeNote(study: study, line: note),
        ],
        if (bridge != null) ...[
          const SizedBox(height: 12),
          MarkdownView(bridge),
        ],
        if (closed.isNotEmpty) const SizedBox(height: 12),
        // R22.5: said once, where the answer was given.
        for (final title in closed)
          TeacherLineView('That closes your gap on $title.'),
      ],
    );
  }
}

class QuizCard extends StatelessWidget {
  const QuizCard({
    super.key,
    required this.quiz,
    required this.state,
    required this.heading,
    required this.changed,
    required this.onCheck,
    this.onRetry,
    this.reasoning,
    this.confidenceNeeded = false,
    this.pending,
  });

  final QuizView quiz;
  final QuizState state;
  final String? heading;
  final VoidCallback changed;
  final VoidCallback onCheck;
  final VoidCallback? onRetry;

  /// What the sure-but-wrong callout offers, when a model can read it.
  final Widget? reasoning;
  final bool confidenceNeeded;

  /// Stands where **Check** was, until the teacher's question is answered.
  final Widget? pending;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final verdict = state.verdictFor(quiz);
    final locked = verdict != null;
    final selected = verdict?.answerIndex ?? state.selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (heading != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(heading!, style: context.text.small),
          ),
        MarkdownView(quiz.prompt),
        const SizedBox(height: 12),
        for (var i = 0; i < quiz.choices.length; i++)
          _choice(context, i, selected, verdict),
        if (!locked) ...[
          const SizedBox(height: 12),
          ConfidencePicker(
            value: state.confidence,
            onChanged: (v) {
              state.confidence = v;
              changed();
            },
          ),
          Disclosure(
            title: 'Explain your thinking (optional)',
            open: state.explain,
            onToggle: () {
              state.explain = !state.explain;
              changed();
            },
            child: _Reasoning(state: state),
          ),
          const SizedBox(height: 8),
          if (pending != null)
            pending!
          else
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                'Check',
                kind: selected == null
                    ? ButtonKind.outlined
                    : ButtonKind.filled,
                onPressed: selected == null || state.busy ? null : onCheck,
              ),
            ),
        ] else ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            label: verdict.correct
                ? 'Correct.'
                : 'Not quite. The correct answer is '
                      '${_letters[verdict.correctIndex]}.',
            child: const SizedBox(height: 1, width: 1),
          ),
          if (!verdict.correct && verdict.highConfidenceMiss) ...[
            OwnBlock(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'You were sure of this one. Compare your reasoning with the '
                    'explanation, line by line.',
                    style: context.text.label,
                  ),
                  ?reasoning,
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Text('Why', style: context.text.small),
          const SizedBox(height: 4),
          MarkdownView(verdict.explanation, style: context.text.bodySmall),
          if (!verdict.correct && onRetry != null)
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton('Try again', onPressed: onRetry),
            ),
        ],
        Container(height: 0, color: c.rule),
      ],
    );
  }

  Widget _choice(
    BuildContext context,
    int i,
    int? selected,
    QuizVerdict? verdict,
  ) {
    final c = context.colors;
    final chosen = selected == i;
    String? tag;
    var color = chosen ? c.accent : c.rule;
    var width = chosen ? 2.0 : 1.0;
    if (verdict != null) {
      if (chosen) {
        tag = verdict.correct ? '✓ Correct' : '✕ Not quite';
        color = verdict.correct ? c.success : c.sevSevere;
      } else if (!verdict.correct && i == verdict.correctIndex) {
        tag = '✓ Correct answer';
        color = c.success;
        width = 2;
      }
    }
    // In the panel a card holds no second boxes: rows between hairlines.
    final plain = context.inPanel;
    return Padding(
      padding: EdgeInsets.only(bottom: plain ? 0 : 8),
      child: Tappable(
        // One name with the parts kept apart, not "C49,408✓ Correct".
        label: [
          _letters[i],
          inlineSpan(
            context,
            quiz.choices[i],
            context.text.bodySmall,
          ).toPlainText(),
          if (tag != null) tag.substring(2),
        ].join(', '),
        onTap: verdict != null
            ? null
            : () {
                state.selected = i;
                changed();
              },
        checked: chosen,
        inGroup: true,
        minHeight: 56,
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 56),
          padding: EdgeInsets.symmetric(
            horizontal: plain ? 4 : 12,
            vertical: 10,
          ),
          decoration: plain
              ? BoxDecoration(
                  color: chosen && verdict == null ? c.accentTint : null,
                  border: Border(
                    top: i == 0 ? BorderSide(color: c.rule) : BorderSide.none,
                    bottom: BorderSide(color: c.rule),
                  ),
                )
              : BoxDecoration(
                  border: Border.all(color: color, width: width),
                  borderRadius: BorderRadius.circular(4),
                ),
          child: Row(
            children: [
              Icon(
                chosen
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 20,
                color: chosen ? c.accent : c.ruleStrong,
              ),
              const SizedBox(width: 8),
              Text(_letters[i], style: context.text.meta),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      inlineSpan(
                        context,
                        quiz.choices[i],
                        context.text.bodySmall,
                      ),
                    ),
                    if (tag != null)
                      Text(
                        tag,
                        style: weighted(
                          context.text.label,
                          FontWeight.w700,
                        ).copyWith(color: color),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Reasoning extends StatefulWidget {
  const _Reasoning({required this.state});
  final QuizState state;

  @override
  State<_Reasoning> createState() => _ReasoningState();
}

class _ReasoningState extends State<_Reasoning> {
  late final _text = TextEditingController(text: widget.state.reasoning);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: _text.text.isEmpty ? null : 'Your reasoning',
    child: TextField(
      controller: _text,
      minLines: 3,
      maxLines: 6,
      maxLength: 600,
      autocorrect: false,
      enableSuggestions: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      style: context.text.bodySmall,
      decoration: const InputDecoration(hintText: 'Your reasoning'),
      buildCounter:
          (context, {required currentLength, required isFocused, maxLength}) =>
              currentLength >= 500
              ? Text('$currentLength / $maxLength', style: context.text.small)
              : null,
      onChanged: (v) {
        widget.state.reasoning = v;
        setState(() {});
      },
    ),
  );
}

/// The field behind **Tell me your reasoning**.
class _Telling extends StatefulWidget {
  const _Telling({
    required this.study,
    required this.quiz,
    required this.state,
  });
  final StudyController study;
  final QuizView quiz;
  final QuizState state;

  @override
  State<_Telling> createState() => _TellingState();
}

class _TellingState extends State<_Telling> {
  late final _text = TextEditingController(text: widget.state.reasoning);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final reasoning = _text.text.trim();
    if (reasoning.isEmpty) return;
    widget.study.followUp(widget.quiz, reasoning);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label: widget.state.reasoning.isEmpty ? null : 'Your reasoning',
          child: TextField(
            controller: _text,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            maxLength: 600,
            autocorrect: false,
            enableSuggestions: false,
            smartDashesType: SmartDashesType.disabled,
            smartQuotesType: SmartQuotesType.disabled,
            style: context.text.bodySmall,
            decoration: const InputDecoration(hintText: 'Your reasoning'),
            onChanged: (v) {
              widget.state.reasoning = v;
              setState(() {});
            },
          ),
        ),
        AppButton(
          'Send to the model',
          kind: ButtonKind.outlined,
          onPressed: _text.text.trim().isEmpty ? null : _send,
        ),
      ],
    ),
  );
}
