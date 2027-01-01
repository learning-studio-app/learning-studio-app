import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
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
    final media = widget.step.media != null && widget.step.media!.clip == null;
    final placeholder = Semantics(
      label: 'Content hidden until you predict or skip.',
      excludeSemantics: true,
      child: Container(
        width: double.infinity,
        height: media ? null : 96,
        constraints: const BoxConstraints(minHeight: 96),
        color: c.sunken,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(16),
        child: Text(
          'Hidden until you predict or skip',
          textAlign: TextAlign.center,
          style: context.text.small,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OwnBlock(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Predict first',
                style: context.text.button.copyWith(color: c.mark),
              ),
              const SizedBox(height: 8),
              MarkdownView(prediction.promptMd),
              const SizedBox(height: 12),
              TextField(
                controller: _text,
                autofocus: layout.pointer || layout.keys,
                minLines: 3,
                maxLines: 8,
                maxLength: 600,
                style: context.text.bodySmall,
                decoration: const InputDecoration(hintText: 'Your prediction'),
                onChanged: (v) => setState(() => _draft.text = v),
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
                  onToggle: () => setState(() => _draft.hint = !_draft.hint),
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
                    kind: ButtonKind.outlined,
                    onPressed: _draft.text.trim().isEmpty
                        ? null
                        : () => study.resolveGate(widget.step, skip: false),
                  ),
                  AppButton(
                    'Skip and show',
                    onPressed: () => study.resolveGate(widget.step, skip: true),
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
    required this.prediction,
    required this.showOwn,
  });

  final StudyController study;
  final PredictionView prediction;

  /// False when the margin column carries the learner's text.
  final bool showOwn;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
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
        if (committed)
          AppButton(
            'Ask about my prediction',
            onPressed: () =>
                study.openAsk('My prediction: ${prediction.text ?? ''}'),
          ),
      ],
    );
  }
}
