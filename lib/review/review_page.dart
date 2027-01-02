import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/review_stop.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/marks.dart';
import '../widgets/markdown/maths.dart';

class ReviewPage extends StatelessWidget {
  const ReviewPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final id = app.seriesId!;
    return Loader<ReviewOverview>(
      id: id,
      version: app.version,
      load: () => app.studio.reviewOverview(seriesId: id),
      builder: (context, review) => _Review(review: review),
    );
  }
}

class _Review extends StatefulWidget {
  const _Review({required this.review});
  final ReviewOverview review;

  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  final _why = <String>{};
  final _later = <String>{};
  bool _closed = false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final review = widget.review;
    final layout = context.layout;
    final suggested = [
      for (final g in review.suggested)
        if (!_later.contains(g.gapId)) g,
      for (final g in review.suggested)
        if (_later.contains(g.gapId)) g,
    ];
    final nothingYet = review.cardCount == 0 && review.suggested.isEmpty;
    final next = review.upcoming
        .take(3)
        .map((u) => '${dueIn(u.dueAt, DateTime.now())} (${u.count})')
        .join(', ');
    return ListView(
      padding: EdgeInsets.all(layout.margin)
          .add(EdgeInsets.only(bottom: context.bottomInset)),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text('Review', style: context.text.display),
                ),
                if (nothingYet)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(
                      'Nothing to review yet. Checks you answer and questions '
                      'you ask will show up here.',
                      style: context.text.body,
                    ),
                  ),
                if (suggested.isNotEmpty) ...[
                  SectionTitle(
                    'Suggested reviews (${suggested.length})',
                    top: 24,
                  ),
                  for (var i = 0; i < suggested.length; i++) ...[
                    const Rule(),
                    _gap(context, app, suggested[i], first: i == 0),
                  ],
                ],
                if (review.cardCount > 0) ...[
                  SectionTitle('Due now (${review.dueCount})', top: 24),
                  if (review.dueCount > 0) ...[
                    Text(
                      '${plural(review.dueCount, 'question')} · about '
                      '${review.dueCount} min',
                      style: context.text.body,
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AppButton(
                        'Start review',
                        kind: suggested.isEmpty
                            ? ButtonKind.filled
                            : ButtonKind.outlined,
                        onPressed: () => app.push(Screen.session),
                      ),
                    ),
                    if (next.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text('Next: $next', style: context.text.small),
                    ],
                  ] else
                    Text(
                      review.upcoming.isEmpty
                          ? 'Nothing due.'
                          : 'Nothing due. Next: '
                                '${dueIn(review.upcoming.first.dueAt, DateTime.now())}, '
                                '${plural(review.upcoming.first.count, 'question')}.',
                      style: context.text.body,
                    ),
                ],
                if (review.closed.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Disclosure(
                    title: 'Closed (${review.closed.length})',
                    open: _closed,
                    onToggle: () => setState(() => _closed = !_closed),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final g in review.closed)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              '✓ ${plainLabel(context, g.classification.concept.title)} · '
                              '${date(g.resolvedAt ?? g.openedAt)}',
                              style: context.text.label,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _gap(
    BuildContext context,
    AppController app,
    GapView gap, {
    required bool first,
  }) {
    final c = context.colors;
    final severity = gap.classification.severity;
    final target = gap.target;
    final where = target == null
        ? 'nothing scheduled'
        : '${mins(gap.minutesLeft)} · in ${target.lectureId} after step '
              '${target.afterStepNumber}';
    final overflow = gap.ops.any((o) => o.status == OpStatus.overflow);
    final orphaned = gap.ops.any((o) => o.status == OpStatus.orphaned);
    final open = _why.contains(gap.gapId);
    final title = plainLabel(context, gap.classification.concept.title);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 0, 4),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: severityColor(c, severity),
            width: switch (severity) {
              Severity.severe => 4,
              Severity.moderate => 3,
              _ => 2,
            },
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              // The line below says the severity in words.
              ExcludeSemantics(child: SeverityMark(severity)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  semanticsLabel: '$title.',
                  style: context.text.button,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text('${severityWord(severity)} · $where', style: context.text.small),
          if (gap.question != null)
            Text(
              '"${gap.question!.questionText}"',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall,
            ),
          const SizedBox(height: 8),
          if (overflow)
            Text(
              'Not scheduled: this lecture already has 30 extra minutes.',
              style: context.text.small,
            ),
          if (orphaned)
            Text('No longer fits this lecture', style: context.text.small),
          Wrap(
            spacing: 4,
            children: [
              if (target != null)
                AppButton(
                  'Start',
                  semanticLabel: 'Start review of $title',
                  kind: first ? ButtonKind.filled : ButtonKind.text,
                  onPressed: () =>
                      app.openStudy(target.lectureId, stopId: target.stopId),
                ),
              AppButton(
                'Later',
                semanticLabel: 'Review $title later',
                onPressed: () => setState(() => _later.add(gap.gapId)),
              ),
              AppButton(
                'Not needed',
                semanticLabel: '$title is not needed',
                onPressed: () async {
                  final yes = await confirm(
                    context,
                    message:
                        'Remove this review? It will not be suggested again '
                        'for this question.',
                    action: 'Remove',
                    cancel: 'Keep',
                  );
                  if (yes) {
                    await app.mutate(
                      () => app.studio.dismissGap(
                        seriesId: app.seriesId!,
                        gapId: gap.gapId,
                      ),
                    );
                  }
                },
              ),
            ],
          ),
          Disclosure(
            title: 'Why suggested?',
            open: open,
            onToggle: () => setState(
              () => open ? _why.remove(gap.gapId) : _why.add(gap.gapId),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(whyText(gap), style: context.text.label),
                for (final op in gap.ops)
                  if (op.status == OpStatus.dismissed)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AppButton(
                        plainLabel(context, 'Restore ${op.title}'),
                        onPressed: () => app.mutate(
                          () => app.studio.restoreOp(
                            seriesId: app.seriesId!,
                            lectureId: op.lectureId,
                            opId: op.opId,
                          ),
                          'Not restored: this lecture already has 30 extra '
                          'minutes.',
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
