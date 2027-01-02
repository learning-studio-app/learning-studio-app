import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../lesson/page_reply.dart';
import '../lesson/turn_view.dart';
import '../lesson/turns.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import 'quiz_question.dart';
import 'study_controller.dart';

/// Shown in place of a step's content until committed or skipped (UX §5.8).
class PredictionGate extends StatefulWidget {
  const PredictionGate({super.key, required this.study, required this.step});
  final StudyController study;
  final StepView step;

  @override
  State<PredictionGate> createState() => _PredictionGateState();
}

class _PredictionGateState extends State<PredictionGate> {
  late final GateDraft _draft = widget.study.gate(widget.step.segmentId);
  late final _text = TextEditingController(text: _draft.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final layout = context.layout;
    final prediction = widget.step.prediction!;
    final study = widget.study;
    // A spoken guess arrives in the draft, not through the field.
    if (_text.text != _draft.text) _text.text = _draft.text;
    final media = widget.step.media != null && widget.step.media!.clip == null;
    final placeholder = Semantics(
      label: 'Content hidden until you predict.',
      excludeSemantics: true,
      child: Container(
        width: double.infinity,
        height: media ? null : 96,
        constraints: const BoxConstraints(minHeight: 96),
        color: c.sunken,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(16),
        child: Text(
          'Hidden until you predict',
          textAlign: TextAlign.center,
          style: context.text.small,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TeacherLineView(prediction.promptMd),
        PageTurn(
          study: study,
          place: TurnPlace.opening,
          stored: (messages) => PageReply(messages, study: study),
        ),
        const SizedBox(height: 16),
        OwnBlock(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The hint names the field only while it is empty.
              Semantics(
                label: _draft.text.isEmpty ? null : 'Your prediction',
                child: TextField(
                  controller: _text,
                  autofocus: layout.pointer || layout.keys,
                  minLines: 3,
                  maxLines: 8,
                  maxLength: 600,
                  autocorrect: false,
                  enableSuggestions: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  style: voiceStyle(context),
                  decoration: const InputDecoration(
                    hintText: 'Your prediction',
                  ),
                  onChanged: (v) => setState(() => _draft.text = v),
                ),
              ),
              const SizedBox(height: 8),
              ConfidencePicker(
                value: _draft.confidence,
                onChanged: (v) => setState(() => _draft.confidence = v),
              ),
              if (prediction.hintMd != null)
                Disclosure(
                  title: 'Show hint',
                  open: _draft.hint,
                  onToggle: () {
                    setState(() => _draft.hint = !_draft.hint);
                    if (_draft.hint) {
                      unawaited(widget.study.hintShown(widget.step.segmentId));
                    }
                  },
                  child: MarkdownView(
                    prediction.hintMd!,
                    style: context.text.bodySmall,
                  ),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  AppButton(
                    'Commit and reveal',
                    kind: ButtonKind.filled,
                    onPressed: _draft.text.trim().isEmpty
                        ? null
                        : () => study.resolveGate(widget.step, skip: false),
                  ),
                  // With the teacher this reply is in the dock.
                  if (!study.withTeacher)
                    AppButton(
                      'Just show me',
                      onPressed: () =>
                          study.resolveGate(widget.step, skip: true),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        media
            ? AspectRatio(aspectRatio: 16 / 9, child: placeholder)
            : placeholder,
      ],
    );
  }
}

class YouPredicted extends StatelessWidget {
  const YouPredicted({super.key, required this.prediction});
  final PredictionView prediction;

  @override
  Widget build(BuildContext context) => OwnBlock(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'You predicted',
          style: context.text.button.copyWith(color: context.colors.mark),
        ),
        const SizedBox(height: 4),
        Text(prediction.text ?? '', style: context.text.bodySmall),
      ],
    ),
  );
}

class PredictionOutcome extends StatelessWidget {
  const PredictionOutcome({
    super.key,
    required this.study,
    required this.step,
    required this.showOwn,
  });

  final StudyController study;
  final StepView step;

  /// False when the margin column carries the learner's text.
  final bool showOwn;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final prediction = step.prediction!;
    final committed = prediction.status == PredictionStatus.committed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (committed && showOwn) ...[
          YouPredicted(prediction: prediction),
          const SizedBox(height: 8),
        ],
        if (!committed) Text('Skipped prediction', style: context.text.small),
        OwnBlock(
          color: c.accent,
          tint: c.accentTint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Key idea',
                style: context.text.button.copyWith(color: c.accent),
              ),
              const SizedBox(height: 4),
              MarkdownView(prediction.keyIdeaMd ?? ''),
            ],
          ),
        ),
        if (committed) ...[
          const SizedBox(height: 16),
          if (study.withTeacher) ...[
            const TeacherLineView(
              'Here is the key idea. Compare it with yours.',
            ),
            const SizedBox(height: 8),
          ],
          // R23.2b: the model's feedback sits under the comparison.
          PageTurn(
            study: study,
            place: TurnPlace.feedback,
            top: 0,
            stored: (messages) => Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: PageReply(messages, study: study),
            ),
          ),
          Semantics(
            container: true,
            explicitChildNodes: true,
            label: 'How did yours compare?',
            child: Segmented<SelfRating>(
              options: const {
                SelfRating.hadIt: 'Had it',
                SelfRating.partly: 'Partly',
                SelfRating.missedIt: 'Missed it',
              },
              value: prediction.selfRating,
              onChanged: (rating) => study.rate(step, rating),
            ),
          ),
          if (prediction.selfRating == SelfRating.missedIt && study.withTeacher)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: TeacherLineView(
                'That is what this step is for. Read on, then try the check.',
              ),
            ),
          // Only a model can read it.
          if (study.turns.reading)
            AppButton(
              'Ask about my prediction',
              onPressed: () =>
                  study.openAsk('My prediction: ${prediction.text ?? ''}'),
            ),
        ],
      ],
    );
  }
}
