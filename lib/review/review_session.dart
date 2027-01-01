import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/quiz_question.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';

class ReviewSession extends StatelessWidget {
  const ReviewSession({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final id = app.seriesId!;
    // The deck is fixed when the session starts.
    return Loader<List<DueCard>>(
      id: id,
      version: 0,
      load: () => app.studio.dueCards(seriesId: id),
      builder: (context, cards) => _Session(cards: cards),
    );
  }
}

class _Session extends StatefulWidget {
  const _Session({required this.cards});
  final List<DueCard> cards;

  @override
  State<_Session> createState() => _SessionState();
}

class _SessionState extends State<_Session> {
  int _index = 0;
  int _correct = 0;
  var _state = QuizState();

  Future<void> _check(AppController app) async {
    final card = widget.cards[_index];
    final choice = _state.selected;
    if (choice == null || _state.busy) return;
    setState(() => _state.busy = true);
    try {
      final result = await app.studio.answerDueCard(
        seriesId: app.seriesId!,
        cardId: card.cardId,
        answerIndex: choice,
        confidence: _state.confidence,
      );
      _state.result = result;
      if (result.verdict.correct) _correct++;
      for (final title in result.closedGaps) {
        app.toast('Gap closed: $title.');
      }
    } on StudioError catch (e) {
      app.handle(e, 'Your answer could not be saved.');
    }
    await app.refresh();
    if (mounted) setState(() => _state.busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final cards = widget.cards;
    final done = _index >= cards.length;
    final result = done ? null : _state.result;
    return Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                done ? 'Review' : '${_index + 1} of ${cards.length}',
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
              : (done ? cards.length : _index) / cards.length,
          minHeight: 2,
          semanticsLabel: 'Review progress',
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(context.layout.margin),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: done
                    ? _summary(context, app)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          QuizCard(
                            key: ValueKey(cards[_index].cardId),
                            quiz: cards[_index].quiz,
                            state: _state,
                            heading: null,
                            changed: () => setState(() {}),
                            onCheck: () => _check(app),
                          ),
                          if (result != null) ...[
                            if (result.concept != null)
                              LinkText(
                                result.concept!.title,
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
                                  _index++;
                                  _state = QuizState();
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
            '$_index reviewed · $_correct correct.'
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
