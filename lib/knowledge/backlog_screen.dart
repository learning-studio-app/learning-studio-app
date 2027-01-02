import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/markdown/maths.dart';
import 'page.dart';
import 'refresher_run.dart';
import 'topic_page.dart';

/// The whole list of waiting refreshers (UX §7.10.5).
class BacklogScreen extends StatefulWidget {
  const BacklogScreen({super.key, required this.seriesId});
  final String seriesId;

  static Future<void> open(BuildContext context, String seriesId) =>
      openScreen<void>(context, BacklogScreen(seriesId: seriesId));

  @override
  State<BacklogScreen> createState() => _BacklogScreenState();
}

class _BacklogScreenState extends State<BacklogScreen> {
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    // The route is not rebuilt by the shell: it listens for itself.
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) => Loader<RefresherBacklog>(
        id: widget.seriesId,
        version: app.version,
        load: () => app.studio.refresherBacklog(seriesId: widget.seriesId),
        builder: _list,
      ),
    );
  }

  Widget _list(BuildContext context, RefresherBacklog backlog) {
    final waiting = backlog.waiting;
    final next = backlog.nextLectureId;
    final headings = {
      RefresherGroup.beforeNext: next == null
          ? 'Before the next lesson'
          : 'Before $next',
      RefresherGroup.worthAnotherLook: 'Worth another look',
      RefresherGroup.notUsedLately: 'Not used for a while',
    };
    return KnowledgePage(
      title: waiting.isEmpty ? 'Refreshers' : 'Refreshers · ${waiting.length}',
      children: [
        if (waiting.isEmpty)
          Text(
            "Nothing to refresh. I'll put things here when a lesson needs "
            "something you haven't used for a while.",
            style: context.text.body,
          ),
        // The core's order; a heading wherever the group changes.
        for (final (i, card) in waiting.indexed) ...[
          if (i == 0 || waiting[i - 1].group != card.group)
            SectionTitle(headings[card.group]!, top: i == 0 ? 0 : 24),
          _Row(
            seriesId: widget.seriesId,
            card: card,
            first: i == 0,
            waiting: true,
          ),
          const Rule(),
        ],
        if (backlog.doneLately.isNotEmpty) ...[
          const SizedBox(height: 16),
          Disclosure(
            title: 'Done lately · ${backlog.doneLately.length}',
            open: _done,
            onToggle: () => setState(() => _done = !_done),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final card in backlog.doneLately)
                  _Row(seriesId: widget.seriesId, card: card),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.seriesId,
    required this.card,
    this.first = false,
    this.waiting = false,
  });

  final String seriesId;
  final RefresherCard card;
  final bool first;
  final bool waiting;

  Future<void> _respond(AppController app, RefresherChoice choice) =>
      app.mutate(
        () => app.studio.respondRefresher(
          seriesId: seriesId,
          refresherId: card.refresherId,
          choice: choice,
        ),
        'That could not be saved.',
      );

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          plainLabel(context, '${card.title} · ${card.minutes} min'),
          style: context.text.label,
        ),
        if (card.note.isNotEmpty)
          Text(
            card.note,
            style: context.text.small.copyWith(color: context.colors.ink2),
          ),
        if (card.doneAt case final done?)
          Text(
            'Done ${date(done)}',
            style: context.text.small.copyWith(color: context.colors.ink2),
          ),
      ],
    );
    final actions = [
      if (waiting) ...[
        AppButton(
          'Start',
          semanticLabel: 'Start ${card.title}',
          kind: first ? ButtonKind.filled : ButtonKind.text,
          onPressed: () => RefresherRunScreen.open(
            context,
            seriesId: seriesId,
            refresherId: card.refresherId,
          ),
        ),
        TooltipVisibility(
          visible: false,
          child: PopupMenuButton<Object>(
            tooltip: 'More for ${card.title}',
            icon: Icon(
              Icons.more_vert,
              color: context.colors.ink2,
              semanticLabel: 'More for ${card.title}',
            ),
            onSelected: (choice) => choice is RefresherChoice
                ? _respond(app, choice)
                : openTopic(context, seriesId, card.topicId),
            itemBuilder: (context) => const [
              PopupMenuItem(value: RefresherChoice.later, child: Text('Later')),
              PopupMenuItem(
                value: RefresherChoice.dontSuggest,
                child: Text("Don't suggest this"),
              ),
              PopupMenuItem(value: 'topic', child: Text('Open topic')),
            ],
          ),
        ),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: context.layout.largeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                words,
                Row(children: actions),
              ],
            )
          : Row(
              children: [
                Expanded(child: words),
                ...actions,
              ],
            ),
    );
  }
}
