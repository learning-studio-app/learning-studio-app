import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../app/layout.dart';
import '../app/shortcuts.dart';
import '../ask/ask_container.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/spine.dart';
import '../widgets/marks.dart';
import 'action_bar.dart';
import 'notes.dart';
import 'outline.dart';
import 'review_stop.dart';
import 'step_view.dart';
import 'study_controller.dart';

const outlineWidth = 280.0;
const askDockWidth = 380.0;
const marginWidth = 240.0;

class StudyPage extends StatefulWidget {
  const StudyPage({super.key, required this.controller});
  final StudyController controller;

  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage> {
  bool _headerHidden = false;
  String? _shown;

  StudyController get study => widget.controller;

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical || n is! ScrollUpdateNotification) {
      return false;
    }
    final delta = n.scrollDelta ?? 0;
    final hide = delta > 0 && n.metrics.pixels > 64
        ? true
        : delta < 0
        ? false
        : _headerHidden;
    if (hide != _headerHidden) setState(() => _headerHidden = hide);
    return false;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: study,
    builder: (context, _) {
      final layout = context.layout;
      if (_shown != study.id) {
        _shown = study.id;
        _headerHidden = false;
      }
      return LayoutBuilder(
        builder: (context, constraints) => _build(context, layout, constraints),
      );
    },
  );

  Widget _build(
    BuildContext context,
    LayoutInfo layout,
    BoxConstraints constraints,
  ) {
    final short = layout.short;
    final docked = study.askOpen && layout.expanded && !short;
    final side =
        study.askOpen &&
        !docked &&
        (short || (!layout.compact && layout.size.width >= 840));
    final pane =
        layout.expanded &&
        !short &&
        study.outlinePane &&
        !study.focus &&
        !(docked && layout.size.width < 1520);
    final content =
        constraints.maxWidth -
        (pane ? outlineWidth : 0) -
        (docked ? askDockWidth : 0) -
        (short ? 56 : 0);
    final margin = layout.expanded && !short && content >= 1008;

    final body = NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: AnimatedSwitcher(
        duration: layout.motion(120),
        layoutBuilder: (current, previous) =>
            Stack(fit: StackFit.expand, children: [...previous, ?current]),
        child: _ItemPage(
          key: ValueKey(study.id),
          study: study,
          item: study.item,
          width: content,
          margin: margin,
        ),
      ),
    );

    final main = Column(
      children: [
        if (short)
          _ShortHeader(study: study)
        else if (layout.expanded)
          _ExpandedHeader(study: study)
        else
          ClipRect(
            child: AnimatedAlign(
              duration: layout.motion(200),
              alignment: Alignment.bottomCenter,
              heightFactor: _headerHidden ? 0 : 1,
              child: _CompactHeader(study: study),
            ),
          ),
        Expanded(child: body),
        if (!short) ActionBar(study: study),
      ],
    );

    return Stack(
      children: [
        Positioned.fill(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (pane)
                Semantics(
                  container: true,
                  explicitChildNodes: true,
                  label: 'Outline',
                  child: Container(
                    width: outlineWidth,
                    decoration: BoxDecoration(
                      border: Border(
                        right: BorderSide(color: context.colors.rule),
                      ),
                    ),
                    child: OutlineList(study: study),
                  ),
                ),
              Expanded(child: main),
              if (short) ActionBar(study: study, vertical: true),
              if (docked)
                SizedBox(
                  width: askDockWidth,
                  child: AskContainer(study: study, mode: AskMode.docked),
                ),
            ],
          ),
        ),
        if (study.askOpen && !docked && side)
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: short ? constraints.maxWidth / 2 : 360,
            child: AskContainer(study: study, mode: AskMode.side),
          ),
        if (study.askOpen && !docked && !side)
          Positioned.fill(
            child: AskContainer(study: study, mode: AskMode.bottom),
          ),
        if (study.noteOpen)
          Positioned.fill(child: NoteEditorOverlay(study: study)),
        if (study.outlineSheet && (!layout.expanded || short))
          Positioned.fill(child: OutlineSheet(study: study)),
      ],
    );
  }
}

/// One step or review stop, with its own scroll position.
class _ItemPage extends StatefulWidget {
  const _ItemPage({
    super.key,
    required this.study,
    required this.item,
    required this.width,
    required this.margin,
  });

  final StudyController study;
  final TimelineItem item;
  final double width;
  final bool margin;

  @override
  State<_ItemPage> createState() => _ItemPageState();
}

class _ItemPageState extends State<_ItemPage> {
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: widget.study.scroll[itemId(widget.item)] ?? 0,
  );
  final _titleFocus = FocusNode(debugLabel: 'step title');
  late TimelineItem _item = widget.item;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      widget.study.scroll[itemId(widget.item)] = _scroll.offset;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          context.layout.keys &&
          FocusManager.instance.primaryFocus?.context?.widget
              is! EditableText) {
        _titleFocus.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(_ItemPage old) {
    super.didUpdateWidget(old);
    _item = widget.item;
  }

  @override
  void dispose() {
    _scroll.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final study = widget.study;
    final compact = layout.compact;
    final column = compact ? widget.width : math.min(680.0, widget.width - 64);
    final inset = compact ? 16.0 : 0.0;
    final content = switch (_item) {
      TimelineItem_Step(:final field0) => StepContent(
        study: study,
        step: field0,
        titleFocus: _titleFocus,
        inset: inset,
        bleed: compact,
        margin: widget.margin,
        maxMediaWidth: compact
            ? widget.width
            : math.min(960.0, widget.width - 64),
        height: layout.size.height,
      ),
      TimelineItem_Stop(:final field0) => ReviewStopView(
        study: study,
        stop: field0,
        titleFocus: _titleFocus,
        inset: inset,
        margin: widget.margin,
      ),
    };
    final total = widget.margin ? column + 24 + marginWidth : column;
    Widget page = SingleChildScrollView(
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(0, 16, 0, layout.short ? 16 : 32),
      child: Align(
        alignment: widget.margin ? Alignment.topLeft : Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.only(left: widget.margin ? 32 : 0),
          child: SizedBox(
            width: total,
            child: DefaultTextStyle.merge(
              style: context.text.body,
              child: _ColumnWidth(column: column, child: content),
            ),
          ),
        ),
      ),
    );
    if (layout.pointer) page = SelectionArea(child: page);
    return page;
  }
}

/// The reading column's width, for children that sit beside the margin.
class _ColumnWidth extends InheritedWidget {
  const _ColumnWidth({required this.column, required super.child});
  final double column;

  @override
  bool updateShouldNotify(_ColumnWidth old) => old.column != column;
}

double columnWidthOf(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_ColumnWidth>()!.column;

List<SpineBar> _bars(StudyController study) => [
  for (final s in study.steps) SpineBar(s.kind, s.durationMin, s.done),
];

List<SpineDiamond> _diamonds(StudyController study) => [
  for (final i in study.items)
    if (i is TimelineItem_Stop)
      SpineDiamond(i.field0.afterStepNumber, !i.field0.complete),
];

String spineMeta(StudyController study) {
  final step = study.anchorStep;
  if (study.item case TimelineItem_Stop(:final field0)) {
    return switch (field0.place) {
      StopPlace.start => 'Before step 1 · ${mins(field0.estMin)}',
      _ => 'Review after step ${step.number} · ${mins(field0.estMin)}',
    };
  }
  var text =
      '${step.number} of ${study.steps.length} · ${clock(step.startMin)}–'
      '${clock(step.startMin + step.durationMin)} · ${kindName(step.kind)}';
  final pending = study.view.pendingReviewMin;
  if (pending > 0) text += ' · +${mins(pending)} review';
  return text;
}

String _spineLabel(StudyController study) {
  final step = study.anchorStep;
  final done = study.steps.where((s) => s.done).length;
  final where = study.item is TimelineItem_Stop
      ? 'Review after step ${step.number}'
      : 'Step ${step.number} of ${study.steps.length}, ${kindName(step.kind)}, '
            'planned ${step.startMin.round()} to '
            '${(step.startMin + step.durationMin).round()} minutes';
  return '$where. $done ${done == 1 ? 'step' : 'steps'} done. Opens outline.';
}

void _openOutline(BuildContext context, StudyController study) {
  if (context.layout.expanded && !context.layout.short) {
    study.outlinePane = !study.outlinePane;
  } else {
    study.outlineSheet = true;
  }
  study.notify();
}

class _SpineControl extends StatefulWidget {
  const _SpineControl({required this.study, this.showMeta = true});
  final StudyController study;
  final bool showMeta;

  @override
  State<_SpineControl> createState() => _SpineControlState();
}

class _SpineControlState extends State<_SpineControl> {
  int? _hover;

  int? _barAt(double x, double width, double gap) {
    final slots = spineSlots(_bars(widget.study), width, gap);
    for (var i = 0; i < slots.length; i++) {
      if (x >= slots[i].$1 && x <= slots[i].$1 + slots[i].$2 + gap) return i;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final study = widget.study;
    final layout = context.layout;
    final gap = layout.compact ? 1.0 : 2.0;
    final step = study.anchorStep;
    final hovered = _hover == null || _hover! >= study.steps.length
        ? null
        : study.steps[_hover!];
    final notes = study.stepNotes.length;
    final inner = LayoutBuilder(
      builder: (context, constraints) {
        Widget spine = Spine(
          bars: _bars(study),
          diamonds: _diamonds(study),
          current: step.number - 1,
          gap: gap,
          height: 20,
        );
        if (layout.pointer) {
          spine = MouseRegion(
            onHover: (e) {
              final at = _barAt(e.localPosition.dx, constraints.maxWidth, gap);
              if (at != _hover) setState(() => _hover = at);
            },
            onExit: (_) => setState(() => _hover = null),
            child: layout.expanded
                ? GestureDetector(
                    excludeFromSemantics: true,
                    onTapUp: (d) {
                      final at = _barAt(
                        d.localPosition.dx,
                        constraints.maxWidth,
                        gap,
                      );
                      if (at != null) study.goToId(study.steps[at].segmentId);
                    },
                    child: spine,
                  )
                : spine,
          );
          spine = Tooltip(
            excludeFromSemantics: true,
            message: hovered == null
                ? 'Outline  O'
                : '${hovered.number}. ${hovered.title} · '
                      '${mins(hovered.durationMin)}',
            child: spine,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            spine,
            if (widget.showMeta)
              Row(
                children: [
                  Flexible(
                    child: Text(
                      spineMeta(study),
                      style: context.text.meta,
                      maxLines: layout.largeText ? null : 1,
                      overflow: layout.largeText ? null : TextOverflow.ellipsis,
                    ),
                  ),
                  if (notes > 0 && !layout.expanded)
                    Text(
                      '  ✎ $notes',
                      style: context.text.meta.copyWith(
                        color: context.colors.mark,
                      ),
                    ),
                ],
              ),
          ],
        );
      },
    );
    return Semantics(
      liveRegion: true,
      child: Tappable(
        onTap: () => _openOutline(context, study),
        label: _spineLabel(study),
        child: inner,
      ),
    );
  }
}

class _Menu extends StatelessWidget {
  const _Menu({required this.study});
  final StudyController study;

  @override
  Widget build(BuildContext context) => PopupMenuButton<void Function()>(
    tooltip: 'Lecture menu',
    icon: const Icon(Icons.more_vert),
    onSelected: (action) => action(),
    itemBuilder: (context) {
      final app = AppScope.of(context);
      PopupMenuItem<void Function()> item(String label, void Function() run) =>
          PopupMenuItem(value: run, child: Text(label));
      return [
        item('Outline', () => _openOutline(context, study)),
        item('Add note', study.openNote),
        if (study.stepNotes.isNotEmpty)
          for (final note in study.stepNotes)
            item(
              'Note: ${note.title.isEmpty ? note.bodyMd : note.title}',
              () => study.openNote(note),
            ),
        item(
          'Lecture details',
          () => app.push(Screen.lecture, study.lectureId),
        ),
        if (context.layout.keys)
          item('Keyboard shortcuts', () => showShortcuts(context)),
      ];
    },
  );
}

class _CompactHeader extends StatelessWidget {
  const _CompactHeader({required this.study});
  final StudyController study;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          AppIconButton(
            Icons.chevron_left,
            label: 'Back',
            onPressed: AppScope.of(context).back,
          ),
          Expanded(
            child: Text(
              '${study.lectureId} · ${study.view.shortTitle}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.label,
              semanticsLabel:
                  'Lecture ${study.view.number}, ${study.view.title}',
            ),
          ),
          _Menu(study: study),
        ],
      ),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: context.layout.margin),
        child: _SpineControl(study: study),
      ),
      const Rule(),
    ],
  );
}

class _ExpandedHeader extends StatelessWidget {
  const _ExpandedHeader({required this.study});
  final StudyController study;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(
          children: [
            AppIconButton(
              Icons.chevron_left,
              label: 'Back',
              onPressed: AppScope.of(context).back,
            ),
            const SizedBox(width: 8),
            Expanded(child: _SpineControl(study: study)),
            const SizedBox(width: 8),
            AppIconButton(
              study.focus
                  ? Icons.close_fullscreen_outlined
                  : Icons.center_focus_strong_outlined,
              label: study.focus ? 'Leave focus' : 'Focus',
              shortcut: 'F',
              selected: study.focus,
              onPressed: () {
                study.focus = !study.focus;
                study.notify();
              },
            ),
            _Menu(study: study),
          ],
        ),
      ),
      const Rule(),
    ],
  );
}

class _ShortHeader extends StatelessWidget {
  const _ShortHeader({required this.study});
  final StudyController study;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          AppIconButton(
            Icons.chevron_left,
            label: 'Back',
            onPressed: AppScope.of(context).back,
          ),
          Expanded(child: _SpineControl(study: study, showMeta: false)),
          const SizedBox(width: 12),
          Text(
            '${study.anchorStep.number}/${study.steps.length}',
            style: context.text.meta,
          ),
          _Menu(study: study),
        ],
      ),
      const Rule(),
    ],
  );
}
