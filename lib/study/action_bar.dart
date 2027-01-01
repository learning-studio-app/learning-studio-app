import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import 'study_controller.dart';

/// Previous, Ask about this, Next (UX §5.4).
class ActionBar extends StatelessWidget {
  const ActionBar({super.key, required this.study, this.vertical = false});
  final StudyController study;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final layout = context.layout;
    final last = study.index == study.items.length - 1;
    final upcoming = last ? null : study.items[study.index + 1];
    var label = 'Next';
    var kind = ButtonKind.filled;
    if (upcoming case TimelineItem_Stop(:final field0) when !field0.complete) {
      label = 'Review · ${mins(field0.estMin)}';
      kind = ButtonKind.mark;
    } else if (last) {
      label = 'Finish lecture';
    } else if (layout.expanded) {
      if (upcoming case TimelineItem_Step(:final field0)) {
        final title = field0.title;
        label =
            'Next: ${title.length > 40 ? '${title.substring(0, 39)}…' : title}';
      }
    }
    final previous = study.index == 0 ? null : study.previous;

    if (vertical) {
      return Container(
        width: 56,
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: c.rule)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            AppIconButton(
              Icons.chevron_left,
              label: 'Previous step',
              size: 56,
              onPressed: previous,
            ),
            AppIconButton(
              Icons.chat_bubble_outline,
              label: 'Ask about this',
              size: 56,
              onPressed: study.openAsk,
            ),
            Tappable(
              onTap: study.next,
              label: label,
              minHeight: 56,
              minWidth: 56,
              alignment: Alignment.center,
              background: kind == ButtonKind.filled ? c.accent : c.markTint,
              child: Icon(
                last ? Icons.check : Icons.chevron_right,
                color: kind == ButtonKind.filled ? c.onAccent : c.mark,
              ),
            ),
          ],
        ),
      );
    }

    final back = layout.expanded
        ? AppButton(
            'Previous',
            icon: Icons.chevron_left,
            semanticLabel: 'Previous step',
            tooltip: 'Previous step  ←',
            onPressed: previous,
          )
        : AppIconButton(
            Icons.chevron_left,
            label: 'Previous step',
            onPressed: previous,
          );
    final ask = AppButton(
      'Ask about this',
      icon: Icons.chat_bubble_outline,
      tooltip: layout.keys ? 'Ask about this  /' : null,
      onPressed: study.openAsk,
    );
    final next = AppButton(
      label,
      kind: kind,
      maxLines: layout.largeText ? 3 : 1,
      trailingIcon: last ? null : Icons.chevron_right,
      expand: layout.largeText,
      tooltip: layout.keys ? 'Next step  →' : null,
      onPressed: study.next,
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: c.paper,
          border: Border(top: BorderSide(color: c.rule)),
        ),
        child: layout.largeText
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      back,
                      const SizedBox(width: 8),
                      Expanded(child: ask),
                    ],
                  ),
                  const SizedBox(height: 8),
                  next,
                ],
              )
            : Row(
                children: [
                  back,
                  Expanded(child: Center(child: ask)),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: layout.compact ? 168 : 380,
                    ),
                    child: next,
                  ),
                ],
              ),
      ),
    );
  }
}
