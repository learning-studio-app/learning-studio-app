import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/markdown/maths.dart';
import 'topic_page.dart';

String standingWords(TopicStanding state) => switch (state) {
  TopicStanding.notSeen => 'new here',
  TopicStanding.developing => 'going well, few answers so far',
  TopicStanding.strong => 'solid',
  TopicStanding.shaky => 'still settling',
  TopicStanding.fading => 'not used for a while',
};

/// **Why this?**: what is believed about the topic, and the answers behind it.
Future<void> showWhyThis(
  BuildContext context,
  String seriesId,
  String conceptId,
) {
  final app = AppScope.of(context);
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Loader<TopicBelief?>(
          id: conceptId,
          version: 0,
          load: () =>
              app.studio.whyThis(seriesId: seriesId, conceptId: conceptId),
          builder: (context, belief) => _Reasons(belief),
        ),
      ),
      actions: [
        FutureBuilder<TopicBelief?>(
          future: app.studio.whyThis(seriesId: seriesId, conceptId: conceptId),
          builder: (context, found) => switch (found.data) {
            final belief? => AppButton(
              'Open topic',
              onPressed: () {
                final navigator = Navigator.of(context)..pop();
                openTopic(
                  navigator.context,
                  seriesId,
                  belief.topicId,
                  why: true,
                );
              },
            ),
            null => const SizedBox.shrink(),
          },
        ),
        AppButton('Close', onPressed: () => Navigator.of(context).pop()),
      ],
    ),
  );
}

class _Reasons extends StatelessWidget {
  const _Reasons(this.belief);
  final TopicBelief? belief;

  @override
  Widget build(BuildContext context) {
    final text = context.text;
    final belief = this.belief;
    if (belief == null) {
      return Text('Nothing is recorded on this yet.', style: text.label);
    }
    final quiet = text.small.copyWith(color: context.colors.ink2);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(plainLabel(context, belief.name), style: text.button),
        ),
        Text(standingWords(belief.state), style: quiet),
        if (belief.mixUp) Text('has caught you more than once', style: quiet),
        for (final reason in belief.reasons) ...[
          const SizedBox(height: 12),
          InlineText(reason.text, style: text.label),
          for (final e in reason.evidence)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 12),
              child: InlineText(
                [
                  date(e.at),
                  e.text,
                  if (e.correct case final right?) right ? 'right' : 'wrong',
                  if (e.confidence case final sure?)
                    'marked ${sure.name} confidence',
                ].join(' · '),
                style: quiet,
              ),
            ),
        ],
      ],
    );
  }
}
