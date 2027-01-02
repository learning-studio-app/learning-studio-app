import 'package:material_ui/material_ui.dart';

import '../app/utc_offset.dart';
import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/quiz_question.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/markdown/maths.dart';

/// How long a new session takes no taps: the second click of a double click
/// that opened it must not pick an answer.
const _settleTime = Duration(milliseconds: 300);

class ReviewSession extends StatefulWidget {
  const ReviewSession({super.key});

  @override
  State<ReviewSession> createState() => _ReviewSessionState();
}

class _ReviewSessionState extends State<ReviewSession>
    with SingleTickerProviderStateMixin {
  // A ticker, not a timer, and one that reduced motion does not shorten.
  late final _settle = AnimationController(
    vsync: this,
    duration: _settleTime,
    animationBehavior: AnimationBehavior.preserve,
  )..forward();

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _settle,
    builder: (context, child) =>
        AbsorbPointer(absorbing: !_settle.isCompleted, child: child),
    child: _session(context),
  );

  Widget _session(BuildContext context) {
    final app = AppScope.of(context);
    final id = app.seriesId!;
    final run = app.reviewRun ??= ReviewRun();
    // The deck is fixed when the session starts.
    if (run.cards != null) return _Session(run: run);
    return Loader<List<DueCard>>(
      id: id,
      version: 0,
      load: () => app.studio.dueCards(seriesId: id),
      builder: (context, cards) {
        run.cards ??= cards;
        return _Session(run: run);
      },
    );
  }
}

class _Session extends StatefulWidget {
  const _Session({required this.run});
  final ReviewRun run;

  @override
  State<_Session> createState() => _SessionState();
}

class _SessionState extends State<_Session> {
  ReviewRun get run => widget.run;

  Future<void> _check(AppController app) async {
    final card = run.cards![run.index];
    final state = run.quiz;
    final choice = state.selected;
    if (choice == null || state.busy) return;
    setState(() => state.busy = true);
    try {
      tellUtcOffset(app.studio);
      final result = await app.studio.answerDueCard(
        seriesId: app.seriesId!,
        cardId: card.cardId,
        answerIndex: choice,
        confidence: state.confidence,
      );
      state.result = result;
      if (result.verdict.correct) run.correct++;
      for (final title in await conceptTitles(
        app.studio,
        app.seriesId!,
        result.closedGaps,
      )) {
        app.toast('Gap closed: $title.');
      }
    } on StudioError catch (e) {
      app.handle(e, 'Your answer could not be saved.');
    }
    await app.refresh();
    state.busy = false;
    if (mounted) setState(() {});
  }

  /// The core names closed gaps by concept id.
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final cards = run.cards!;
    final done = run.index >= cards.length;
    final result = done ? null : run.quiz.result;
    return Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                done ? 'Review' : '${run.index + 1} of ${cards.length}',
                style: context.text.meta,
              ),
            ),
            AppIconButton(
              Icons.close,
              label: 'Leave review',
              onPressed: app.back,
            ),
          ],
        ),
        LinearProgressIndicator(
          value: cards.isEmpty
              ? 1
              : (done ? cards.length : run.index) / cards.length,
          minHeight: 2,
          semanticsLabel: 'Review progress',
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(context.layout.margin)
                .add(EdgeInsets.only(bottom: context.bottomInset)),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: done
                    ? _summary(context, app)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          QuizCard(
                            key: ValueKey(cards[run.index].cardId),
                            quiz: cards[run.index].quiz,
                            state: run.quiz,
                            heading: null,
                            changed: () => setState(() {}),
                            onCheck: () => _check(app),
                          ),
                          if (result != null) ...[
                            if (result.concept != null)
                              LinkText(
                                plainLabel(context, result.concept!.title),
                                onTap: () => app.push(
                                  Screen.concept,
                                  result.concept!.conceptId,
                                ),
                              ),
                            if (result.nextDueAt != null)
                              Text(
                                'Next review: '
                                '${dueIn(result.nextDueAt!, DateTime.now())}',
                                style: context.text.label,
                              ),
                            const SizedBox(height: 12),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: AppButton(
                                'Next',
                                kind: ButtonKind.filled,
                                onPressed: () => setState(() {
                                  run.index++;
                                  run.quiz = QuizState();
                                }),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _summary(BuildContext context, AppController app) {
    final id = app.seriesId!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Loader<ReviewOverview>(
          id: 'summary',
          version: app.version,
          load: () => app.studio.reviewOverview(seriesId: id),
          builder: (context, review) => Text(
            '${run.index} reviewed · ${run.correct} correct.'
            '${review.upcoming.isEmpty ? '' : ' Next due ${dueIn(review.upcoming.first.dueAt, DateTime.now())}.'}',
            style: context.text.heading,
          ),
        ),
        const SizedBox(height: 16),
        AppButton('Done', kind: ButtonKind.filled, onPressed: app.back),
      ],
    );
  }
}
