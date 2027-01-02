import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/quiz_question.dart';
import '../widgets/controls.dart';
import '../widgets/loader.dart';
import '../widgets/markdown/inline.dart';
import '../widgets/markdown/maths.dart';
import '../widgets/markdown/markdown_view.dart';
import 'belief_line.dart';
import 'page.dart';

/// A refresher (R30.7, UX §7.10.2): the bridge, one to three checks, and the
/// closing line. Course records don't change.
class RefresherRunScreen extends StatelessWidget {
  const RefresherRunScreen({
    super.key,
    required this.seriesId,
    required this.refresherId,
  });

  final String seriesId;
  final String refresherId;

  /// Opens over the current screen. True when it was finished.
  static Future<bool> open(
    BuildContext context, {
    required String seriesId,
    required String refresherId,
  }) async =>
      await openScreen<bool>(
        context,
        RefresherRunScreen(seriesId: seriesId, refresherId: refresherId),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Loader<RefresherRun>(
      id: refresherId,
      // Read once: answering must not restart the run.
      version: 0,
      load: () =>
          app.studio.refresherRun(seriesId: seriesId, refresherId: refresherId),
      builder: (context, run) => _Run(seriesId: seriesId, run: run),
      errorBuilder: (context) => KnowledgePage(
        title: 'Refresher',
        children: [
          Text(
            'This refresher could not be opened. Your progress is not affected.',
            style: context.text.body,
          ),
        ],
      ),
    );
  }
}

class _Run extends StatefulWidget {
  const _Run({required this.seriesId, required this.run});
  final String seriesId;
  final RefresherRun run;

  @override
  State<_Run> createState() => _RunState();
}

class _RunState extends State<_Run> {
  late int _index = widget.run.nextCheck;
  late ConceptQuestion? _question = widget.run.checks.elementAtOrNull(_index);
  int? _chosen;
  Confidence? _confidence;
  ConceptCheckResult? _result;
  BeliefLine? _closing;
  bool _done = false;
  bool _busy = false;

  late final AppController _app = AppScope.of(context);

  @override
  void initState() {
    super.initState();
    // Left after the last answer: only the closing line is still to come.
    final run = widget.run;
    if (run.checks.isNotEmpty && run.nextCheck >= run.checks.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
    }
  }

  String get _id => widget.run.refresher.refresherId;
  bool get _last => _index + 1 >= widget.run.checks.length;

  Future<void> _check() async {
    final question = _question!;
    setState(() => _busy = true);
    ConceptCheckResult? result;
    await _app.mutate(() async {
      result = await _app.studio.answerConceptCheck(
        answer: ConceptCheckAnswer(
          seriesId: widget.seriesId,
          lectureId: widget.run.lectureId,
          refresherId: _id,
          conceptId: question.conceptId,
          quizId: question.quizId,
          answerIndex: _chosen!,
          confidence: _confidence,
        ),
      );
    }, 'Your answer could not be saved.');
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = result;
    });
    if (result != null && result!.next == null && _last) await _finish();
  }

  Future<void> _finish() async {
    BeliefLine? closing;
    final done = await _app.mutate(() async {
      closing = await _app.studio.finishRefresher(
        seriesId: widget.seriesId,
        refresherId: _id,
      );
    }, 'The refresher could not be closed.');
    if (!mounted) return;
    setState(() {
      _done = done;
      _closing = closing;
    });
  }

  void _on(ConceptQuestion next) => setState(() {
    _question = next;
    _chosen = null;
    _confidence = null;
    _result = null;
  });

  Future<void> _leave() async {
    // With no check to answer, going back is what finishes it.
    if (!_done && widget.run.checks.isEmpty) await _finish();
    if (!mounted) return;
    final lecture = widget.run.lectureId;
    final study = _app.study;
    // Back in the lesson it was opened from, or on to the one it is for.
    final there =
        _app.route.screen == Screen.study && study?.lectureId == lecture;
    Navigator.of(context).pop(true);
    if (lecture != null && !there) _app.openStudy(lecture);
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final card = run.refresher;
    final question = _question;
    final result = _result;
    final c = context.colors;
    final lecture = run.lectureId;
    // The verdict closes the run once: not twice in the same words.
    final verdict = result?.line;
    final page = KnowledgePage(
      title: 'Refresher · ${card.title} · ${card.minutes} min',
      children: [
        MarkdownView(run.bridgeMd),
        const SizedBox(height: 24),
        if (question != null) ...[
          Text(
            'Check ${_index + 1} of ${run.checks.length}',
            style: context.text.small,
          ),
          const SizedBox(height: 8),
          MarkdownView(question.promptMd),
          const SizedBox(height: 12),
          for (final (i, choice) in question.choices.indexed)
            _Choice(
              choice,
              first: i == 0,
              chosen: _chosen == i,
              correct: result != null && result.correctIndex == i,
              onTap: result != null || _busy
                  ? null
                  : () => setState(() => _chosen = i),
            ),
          const SizedBox(height: 12),
          if (result == null) ...[
            ConfidencePicker(
              value: _confidence,
              onChanged: (v) => setState(() => _confidence = v),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                'Check',
                kind: ButtonKind.filled,
                onPressed: _chosen == null || _busy ? null : _check,
              ),
            ),
          ],
        ],
        if (result != null) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              result.correct ? 'Correct.' : 'Not quite.',
              style: context.text.button.copyWith(
                color: result.correct ? c.success : c.sevSevere,
              ),
            ),
          ),
          const SizedBox(height: 4),
          MarkdownView(result.explanationMd),
          if (result.bridgeMd case final bridge?) ...[
            const SizedBox(height: 12),
            Text('The short version', style: context.text.small),
            const SizedBox(height: 4),
            MarkdownView(bridge),
          ],
          if (verdict != null && verdict.text != _closing?.text) ...[
            const SizedBox(height: 16),
            BeliefLineView(verdict, seriesId: widget.seriesId),
          ],
        ],
        if (_closing case final closing?) ...[
          const SizedBox(height: 16),
          BeliefLineView(closing, seriesId: widget.seriesId),
        ],
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: _done || question == null
              ? AppButton(
                  lecture == null ? 'Done' : 'Back to $lecture',
                  kind: ButtonKind.filled,
                  onPressed: _leave,
                )
              : result == null
              ? const SizedBox.shrink()
              : result.next != null
              ? AppButton(
                  'Try again',
                  kind: ButtonKind.filled,
                  onPressed: () => _on(result.next!),
                )
              : !_last
              ? AppButton(
                  'Next check',
                  kind: ButtonKind.filled,
                  onPressed: () => _on(run.checks[++_index]),
                )
              // Closing failed: it can be tried again.
              : AppButton('Finish', onPressed: _finish),
        ),
      ],
    );
    // Finished counts as finished however it is left.
    return PopScope<bool>(
      canPop: !_done,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) Navigator.of(context).pop(true);
      },
      child: page,
    );
  }
}

/// A choice as a plain row between hairlines.
class _Choice extends StatelessWidget {
  const _Choice(
    this.text, {
    required this.first,
    required this.chosen,
    required this.correct,
    required this.onTap,
  });

  final String text;
  final bool first;
  final bool chosen;

  /// The key, known once answered.
  final bool correct;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tappable(
      onTap: onTap,
      checked: chosen,
      inGroup: true,
      label: [
        spokenLabel(context, text),
        if (correct) 'Correct answer',
      ].join(', '),
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        decoration: BoxDecoration(
          color: chosen ? c.accentTint : null,
          border: Border(
            top: first ? BorderSide(color: c.rule) : BorderSide.none,
            bottom: BorderSide(color: c.rule),
          ),
        ),
        child: Row(
          children: [
            Icon(
              correct
                  ? Icons.check
                  : chosen
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 20,
              color: correct
                  ? c.success
                  : chosen
                  ? c.accent
                  : c.ruleStrong,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text.rich(inlineSpan(context, text, context.text.body)),
            ),
          ],
        ),
      ),
    );
  }
}
