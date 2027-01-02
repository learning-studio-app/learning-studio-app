import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/marks.dart';
import '../widgets/markdown/maths.dart';
import 'review_stop.dart';
import 'study_controller.dart';
import '../material/add_material.dart';

class OutlineGroup {
  OutlineGroup(this.key, this.title, {this.divider = false});
  final String key;
  final String title;

  /// A break: a full-width row without steps to count.
  final bool divider;
  final List<TimelineItem> items = [];

  List<StepView> get steps => [
    for (final i in items)
      if (i is TimelineItem_Step) i.field0,
  ];
}

/// Groups steps by their first objective (UX §5.3).
List<OutlineGroup> groupOutline(
  List<TimelineItem> items,
  List<Objective> objectives,
) {
  final groups = <OutlineGroup>[];
  final texts = {for (final o in objectives) o.objectiveId: o.text};
  final lastStep = items.whereType<TimelineItem_Step>().lastOrNull?.field0;
  String? objective;
  OutlineGroup? current;
  final pending = <TimelineItem>[];
  for (final item in items) {
    if (item is TimelineItem_Stop) {
      (current?.items ?? pending).add(item);
      continue;
    }
    final step = (item as TimelineItem_Step).field0;
    if (step.kind == StepKind.break_) {
      groups.add(
        OutlineGroup(
          step.segmentId,
          'Break · ${mins(step.durationMin)}',
          divider: true,
        )..items.add(item),
      );
      current = null;
      objective = null;
      continue;
    }
    // The closing recap sums up every objective, so it stands on its own.
    if (step.kind == StepKind.recap && identical(step, lastStep)) {
      current = OutlineGroup(step.segmentId, 'Wrap-up');
      groups.add(current);
    } else if (step.objectiveId == null) {
      if (current == null) {
        current = groups.isEmpty
            ? OutlineGroup(step.segmentId, 'Start')
            : groups.lastWhere((g) => !g.divider, orElse: () => groups.last);
        if (groups.isEmpty) groups.add(current);
      }
    } else if (current == null || step.objectiveId != objective) {
      objective = step.objectiveId;
      current = OutlineGroup(
        step.segmentId,
        texts[objective] ?? 'Objective $objective',
      );
      groups.add(current);
    }
    current.items
      ..addAll(pending)
      ..add(item);
    pending.clear();
  }
  if (pending.isNotEmpty) {
    (groups.isEmpty
            ? (groups..add(OutlineGroup('start', 'Start'))).first
            : groups.last)
        .items
        .addAll(pending);
  }
  return groups;
}

String _plain(String title) => title.replaceAll('`', '');

class OutlineList extends StatefulWidget {
  const OutlineList({super.key, required this.study});
  final StudyController study;

  @override
  State<OutlineList> createState() => _OutlineListState();
}

class _OutlineListState extends State<OutlineList> {
  final _current = GlobalKey();
  final _currentFocus = FocusNode();
  String? _centred;

  StudyController get study => widget.study;

  void _centre() {
    if (_centred == study.id) return;
    _centred = study.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _current.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(target, alignment: .5);
      if (context.layout.keys && !context.layout.expanded) {
        _currentFocus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _currentFocus.dispose();
    super.dispose();
  }

  Future<void> _menu(BuildContext anchor, StepView step) async {
    final box = anchor.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(box.size.topRight(Offset.zero));
    final done = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        PopupMenuItem(
          value: !step.done,
          child: Text(step.done ? 'Mark not done' : 'Mark done'),
        ),
        PopupMenuItem(
          onTap: () => showAddMaterial(
            context,
            study.app,
            MaterialStep(
              seriesId: study.seriesId,
              lectureId: study.lectureId,
              stepId: step.segmentId,
              stepNumber: step.number,
            ),
          ),
          child: const Text('Add your own material'),
        ),
      ],
    );
    if (done != null) await study.setDone(step, done);
  }

  @override
  Widget build(BuildContext context) {
    _centre();
    final app = AppScope.of(context);
    final groups = groupOutline(study.items, study.view.objectives);
    final currentId = study.id;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, group) in groups.indexed)
                  if (group.divider)
                    _divider(context, group, currentId)
                  else
                    ..._group(
                      context,
                      group,
                      currentId,
                      // The same objective again, further on.
                      continued: groups
                          .take(i)
                          .any((g) => !g.divider && g.title == group.title),
                    ),
              ],
            ),
          ),
        ),
        const Rule(),
        Tappable(
          onTap: () {
            study.outlineSheet = false;
            app.push(Screen.lecture, study.lectureId);
          },
          alignment: Alignment.center,
          child: Text(
            'Lesson details',
            style: context.text.label.copyWith(color: context.colors.accent),
          ),
        ),
      ],
    );
  }

  Widget _divider(
    BuildContext context,
    OutlineGroup group,
    String currentId,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Tappable(
        key: group.items.any((i) => itemId(i) == currentId) ? _current : null,
        onTap: () => study.goToId(itemId(group.items.first)),
        selected: itemId(group.items.first) == currentId,
        background: itemId(group.items.first) == currentId
            ? context.colors.accentTint
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              const Expanded(child: Rule()),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  plainLabel(context, group.title),
                  style: context.text.small,
                ),
              ),
              const Expanded(child: Rule()),
            ],
          ),
        ),
      ),
      for (final item in group.items.skip(1))
        if (item is TimelineItem_Stop) _stop(context, item.field0, currentId),
    ],
  );

  List<Widget> _group(
    BuildContext context,
    OutlineGroup group,
    String currentId, {
    required bool continued,
  }) {
    final title =
        '${plainLabel(context, _plain(group.title))}${continued ? ' (continued)' : ''}';
    final open =
        study.groups[group.key] ??
        group.items.any((i) => itemId(i) == currentId);
    final steps = group.steps;
    final done = steps.where((s) => s.done).length;
    final minutes = steps.fold(0.0, (a, s) => a + s.durationMin);
    return [
      Tappable(
        onTap: () {
          study.groups[group.key] = !open;
          study.notify();
        },
        expandedState: open,
        label:
            '$title, $done of ${steps.length} done, '
            '${mins(minutes)}',
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              Icon(
                open ? Icons.expand_more : Icons.chevron_right,
                size: 20,
                color: context.colors.ink2,
              ),
              const SizedBox(width: 4),
              // At large text the count goes under, leaving the title the
              // width it needs to break between words.
              Expanded(
                child: _sideBySide(context, [
                  _Title(
                    title,
                    style: weighted(context.text.label, FontWeight.w600),
                  ),
                  Text(
                    '$done/${steps.length} · ${mins(minutes)}',
                    style: context.text.meta,
                  ),
                ]),
              ),
            ],
          ),
        ),
      ),
      if (open)
        for (final item in group.items)
          switch (item) {
            TimelineItem_Step(:final field0) => _row(
              context,
              field0,
              currentId,
            ),
            TimelineItem_Stop(:final field0) => _stop(
              context,
              field0,
              currentId,
            ),
          },
      const Rule(),
    ];
  }

  /// A title and its figures: side by side, stacked at large text.
  Widget _sideBySide(BuildContext context, List<Widget> parts) =>
      context.layout.largeText
      ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: parts)
      : Row(
          children: [
            Expanded(child: parts.first),
            const SizedBox(width: 8),
            parts.last,
          ],
        );

  /// Wide enough for the largest step number at this text size.
  double _numberWidth(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: '${study.steps.length}', style: context.text.meta),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return math.max(24, width + 6);
  }

  Widget _row(BuildContext context, StepView step, String currentId) {
    final c = context.colors;
    final current = step.segmentId == currentId;
    return Builder(
      key: current ? _current : null,
      builder: (anchor) => Row(
        children: [
          Expanded(
            child: Tappable(
              onTap: () => study.goToId(step.segmentId),
              onMenu: () => _menu(anchor, step),
              focusNode: current ? _currentFocus : null,
              selected: current,
              minHeight: 56,
              background: current ? c.accentTint : null,
              label:
                  'Step ${step.number}, ${plainLabel(context, _plain(step.title))}, '
                  '${kindName(step.kind)}, ${mins(step.durationMin)}, '
                  '${current
                      ? 'current'
                      : step.done
                      ? 'done'
                      : 'to do'}',
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 0, 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      child: Text(
                        current
                            ? '●'
                            : step.done
                            ? '✓'
                            : '○',
                        style: context.text.meta.copyWith(
                          color: current ? c.accent : c.ink2,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: _numberWidth(context),
                      child: Text(
                        '${step.number}',
                        softWrap: false,
                        style: context.text.meta,
                      ),
                    ),
                    Expanded(
                      child: _sideBySide(context, [
                        _Title(
                          plainLabel(context, _plain(step.title)),
                          style: context.text.label,
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(kindIcon(step.kind), size: 16, color: c.ink3),
                            const SizedBox(width: 4),
                            Text(
                              '${step.durationMin.round()}m',
                              style: context.text.meta,
                            ),
                          ],
                        ),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Builder(
            builder: (button) => AppIconButton(
              Icons.more_horiz,
              label: 'Options for step ${step.number}',
              color: c.ink3,
              onPressed: () => _menu(button, step),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stop(BuildContext context, ReviewStop stop, String currentId) {
    final current = stop.stopId == currentId;
    final concept = stopConcept(stop);
    final text =
        '${stop.complete ? '◆ ✓' : '◇'} Review'
        '${concept == null ? '' : ': $concept'} · '
        '${stop.complete ? 'done' : mins(stop.estMin)}';
    return Tappable(
      key: current ? _current : null,
      onTap: () => study.goToId(stop.stopId),
      selected: current,
      background: current ? context.colors.markTint : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(36, 8, 12, 8),
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: context.text.label.copyWith(color: context.colors.mark),
        ),
      ),
    );
  }
}

/// Bottom sheet (compact, short) or left side sheet (medium).
class OutlineSheet extends StatelessWidget {
  const OutlineSheet({super.key, required this.study});
  final StudyController study;

  void _close() {
    study.outlineSheet = false;
    study.notify();
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final c = context.colors;
    final bottom = layout.compact;
    final panel = Material(
      color: c.surface,
      elevation: 0,
      borderRadius: bottom
          ? const BorderRadius.vertical(top: Radius.circular(12))
          : null,
      child: SafeArea(
        top: !bottom,
        right: bottom,
        child: Column(
          children: [
            if (bottom)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onVerticalDragEnd: (d) {
                  if ((d.primaryVelocity ?? 0) > 0) _close();
                },
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Container(width: 32, height: 4, color: c.ruleStrong),
                ),
              ),
            Row(
              children: [
                const SizedBox(width: 16),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text('Outline', style: context.text.button),
                  ),
                ),
                AppIconButton(
                  Icons.close,
                  label: 'Close outline',
                  onPressed: _close,
                ),
              ],
            ),
            const Rule(),
            Expanded(child: OutlineList(study: study)),
          ],
        ),
      ),
    );
    return FocusScope(
      autofocus: true,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: _close,
              excludeFromSemantics: true,
              child: const ColoredBox(color: Color(0x66000000)),
            ),
          ),
          if (bottom)
            Positioned.fill(
              top: null,
              child: LayoutBuilder(
                builder: (context, _) => SizedBox(
                  height: (layout.size.height * .92) - 64,
                  child: panel,
                ),
              ),
            )
          else
            Positioned(
              top: 0,
              bottom: 0,
              left: 0,
              width: 320 + MediaQuery.paddingOf(context).left,
              child: panel,
            ),
        ],
      ),
    );
  }
}

/// A title that breaks between words, or at a hyphen or a capital inside a
/// name, and never through a syllable. A word too wide even then is set
/// smaller.
class _Title extends StatelessWidget {
  const _Title(this.text, {required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      var shown = text;
      var scaler = MediaQuery.textScalerOf(context);
      var longest = _longest(context, shown, scaler);
      if (longest > room.maxWidth) {
        shown = shown.replaceAll(_breaks, '\u200B');
        longest = _longest(context, shown, scaler);
      }
      if (longest > room.maxWidth) {
        final size = style.fontSize!;
        scaler = TextScaler.linear(
          scaler.scale(size) / size * (room.maxWidth / longest) * .98,
        );
      }
      final large = context.layout.largeText;
      return Text(
        shown,
        style: style,
        textScaler: scaler,
        maxLines: large ? null : 2,
        overflow: large ? null : TextOverflow.ellipsis,
        semanticsLabel: text,
      );
    },
  );

  static final _breaks = RegExp(
    r'(?<=[a-z0-9])(?=[A-Z][a-z])|(?<=[_./(])(?=[A-Za-z])',
  );

  /// The width of the widest piece that cannot be broken.
  double _longest(BuildContext context, String text, TextScaler scaler) {
    var widest = 0.0;
    for (final word in text.split(RegExp('[ \u200B]|(?<=-)'))) {
      final painter = TextPainter(
        text: TextSpan(text: word, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
    }
    return widest;
  }
}
