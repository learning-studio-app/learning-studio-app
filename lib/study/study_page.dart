import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../app/layout.dart';
import '../app/shortcuts.dart';
import '../lesson/conversation_drawer.dart';
import '../lesson/dock_state.dart';
import '../lesson/reply_dock.dart';
import '../lesson/transcript_page.dart';
import '../lesson/turn_text.dart';
import '../lesson/voice_widgets.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/spine.dart';
import '../widgets/marks.dart';
import '../widgets/teacher_line.dart';
import 'notes.dart';
import 'outline.dart';
import 'review_stop.dart';
import 'step_view.dart';
import 'study_controller.dart';

const outlineWidth = 280.0;
const marginWidth = 240.0;

/// The lesson: spine, page, conversation and dock.
class StudyPage extends StatefulWidget {
  const StudyPage({super.key, required this.controller, this.recapBuilder});
  final StudyController controller;

  /// Builds the recap page (R22.6): the lesson's facts around [body], the
  /// authored recap.
  final Widget Function(BuildContext, StudyController, Widget body)?
  recapBuilder;

  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage> {
  bool _headerHidden = false;
  String? _shown;

  bool _dockFocused = false;

  /// What the open conversation asks for, to show its newest exchange whole.
  double _wanted = 0;

  /// The compact header lies over the page, so that hiding it never resizes
  /// the scroll view in the middle of a gesture.
  double _headerHeight = 0;

  StudyController get study => widget.controller;

  /// Whether the dock shows the voice strip and can offer Talk; only a change
  /// in these rebuilds the page.
  final _voice = ValueNotifier((false, false));
  bool get _speaks => study.app.services.speech.canSpeak;

  void _onVoice() =>
      _voice.value = (study.voice.showStrip, study.voice.canTalk);

  @override
  void initState() {
    super.initState();
    _listenToVoice();
  }

  @override
  void didUpdateWidget(StudyPage old) {
    super.didUpdateWidget(old);
    if (old.controller != study) _listenToVoice();
  }

  void _listenToVoice() {
    if (!_speaks) return;
    study.voice
      ..removeListener(_onVoice)
      ..addListener(_onVoice);
    // Once built: a page with Read aloud on is read from here.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) study.notify();
    });
  }

  @override
  void dispose() {
    if (_speaks) study.voice.removeListener(_onVoice);
    _voice.dispose();
    super.dispose();
  }

  bool _onMetrics(ScrollMetrics metrics, int depth) {
    if (depth != 0 || metrics.axis != Axis.vertical) return false;
    // A page too short to scroll always has its header.
    if (metrics.maxScrollExtent <= metrics.minScrollExtent && _headerHidden) {
      _after(() => _headerHidden = false);
    }
    return false;
  }

  /// Metrics can change during layout.
  void _after(VoidCallback change) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(change);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  bool _onScroll(ScrollNotification n) {
    _onMetrics(n.metrics, n.depth);
    final m = n.metrics;
    // The learner has moved: the re-entry line has been said.
    if (n is UserScrollNotification &&
        n.depth == 0 &&
        n.direction != ScrollDirection.idle) {
      study.dismissReentry();
    }
    if (n.depth != 0 ||
        m.axis != Axis.vertical ||
        n is! ScrollUpdateNotification ||
        context.layout.expanded) {
      return false;
    }
    // The bounce past either end is not the learner changing direction.
    if (m.pixels >= m.maxScrollExtent || m.pixels < m.minScrollExtent) {
      return false;
    }
    final delta = n.scrollDelta ?? 0;
    // Settling back from the end also drifts backwards; only a finger, or a
    // move well clear of the end, brings the header back.
    final hide = delta > 0 && m.pixels > 64
        ? true
        : delta < 0 && (n.dragDetails != null || m.extentAfter > 48)
        ? false
        : _headerHidden;
    if (hide != _headerHidden) setState(() => _headerHidden = hide);
    return false;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // The voice strip takes the prompt's place when a session starts or ends.
    listenable: _speaks ? Listenable.merge([study, _voice]) : study,
    builder: (context, _) {
      final layout = context.layout;
      if (_shown != study.id) {
        _shown = study.id;
        _headerHidden = false;
        _wanted = 0;
      }
      if (!study.askOpen) _wanted = 0;
      // Pace and model settings live on the app.
      AppScope.of(context);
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
    final keyboard =
        MediaQueryData.fromView(View.of(context)).viewInsets.bottom > 0;
    final pane = layout.expanded && !short && study.outlinePane && !study.focus;
    final insets = MediaQuery.paddingOf(context);
    final content =
        constraints.maxWidth -
        insets.horizontal -
        (pane ? outlineWidth : 0) -
        (short ? 56 : 0);
    final margin = layout.expanded && !short && content >= 1008;
    final column = layout.compact ? content : math.min(680.0, content - 64);

    /// The dock and the drawer are exactly as wide as the reading column.
    Widget aligned(Widget child) => Align(
      alignment: margin ? Alignment.bottomLeft : Alignment.bottomCenter,
      heightFactor: 1,
      child: Padding(
        padding: EdgeInsets.only(left: margin ? 32 : 0),
        child: SizedBox(width: column, child: child),
      ),
    );

    final model = dockModel(study);
    // The teacher's next move, always above the row (UX §5.4). Not where the
    // keyboard has left no room for it.
    final strip = _voice.value.$1;
    final hasPrompt =
        (strip ||
            study.reentryLine != null ||
            model.prompt != null ||
            model.replies.isNotEmpty) &&
        !(keyboard && constraints.maxHeight < 360);
    Widget prompt() => Container(
      key: const ValueKey('prompt'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: context.colors.paper,
        border: Border(top: BorderSide(color: context.colors.rule)),
      ),
      child: aligned(
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight * .4),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(16, layout.compact ? 6 : 4, 8, 0),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: layout.compact ? 36 : 44),
              child: strip
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        VoiceStrip(study: study),
                        // The strip takes the question's line, not the
                        // replies.
                        if (model.replies.isNotEmpty)
                          DockPrompt(
                            study: study,
                            model: DockModel(replies: model.replies),
                          ),
                      ],
                    )
                  : DockPrompt(study: study, model: model, lines: 2),
            ),
          ),
        ),
      ),
    );

    final overlaid = !short && !layout.expanded;
    final keyboardHides = keyboard && _dockFocused;
    final page = AnimatedSwitcher(
      duration: layout.motion(120),
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.expand, children: [...previous, ?current]),
      child: _ItemPage(
        key: ValueKey(study.id),
        study: study,
        item: study.item,
        width: content,
        margin: margin,
        top: overlaid && !keyboardHides ? _headerHeight : 0,
        recap: switch (widget.recapBuilder) {
          null => null,
          final build => (body) => build(context, study, body),
        },
        // A page on its way out must not move this one's header or prompt.
        onScroll: (id, n) => id == study.id ? _onScroll(n) : false,
        onMetrics: (id, metrics, depth) =>
            id == study.id ? _onMetrics(metrics, depth) : false,
      ),
    );

    final body = LayoutBuilder(
      builder: (context, space) {
        final most = space.maxHeight;
        final full = study.drawerFull;
        // As tall as the newest exchange needs, from 120 to 46 % (UX §6.1).
        final share = layout.largeText ? .6 : .46;
        // On one's own pace the drawer holds the reply field too.
        final floor = study.withTeacher
            ? 120.0
            : layout.largeText
            ? 192.0
            : 136.0;
        // It leaves some of the page in sight, whatever the text size.
        final sized = math.max(
          floor,
          math.min(math.min(_wanted, layout.size.height * share), most - 120),
        );
        final height = math.min(
          most,
          full
              ? (keyboard ? most : layout.size.height * .92)
              : keyboard && most >= 360
              ? math.min(sized, most * .65)
              : keyboard
              ? math.max(_wanted, floor)
              : sized,
        );
        return Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(key: const ValueKey('page'), child: page),
                  if (overlaid)
                    Positioned(
                      key: const ValueKey('header'),
                      left: 0,
                      right: 0,
                      top: 0,
                      child: ClipRect(
                        child: AnimatedAlign(
                          duration: layout.motion(200),
                          alignment: Alignment.bottomCenter,
                          heightFactor: _headerHidden || keyboardHides ? 0 : 1,
                          child: _Measured(
                            onHeight: (h) {
                              if (mounted && h != _headerHeight) {
                                setState(() => _headerHeight = h);
                              }
                            },
                            child: ColoredBox(
                              color: context.colors.paper,
                              child: _CompactHeader(study: study),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (study.askOpen && !short)
              // The animation must not outgrow a region that just shrank.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: most),
                child: aligned(
                  AnimatedContainer(
                    duration: layout.motion(200),
                    curve: Curves.easeOut,
                    height: height,
                    child: ConversationDrawer(
                      study: study,
                      footer: !study.withTeacher,
                      tight: keyboard,
                      onWanted: (h) {
                        if (mounted) setState(() => _wanted = h);
                      },
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );

    final dock = Focus(
      skipTraversal: true,
      canRequestFocus: false,
      onFocusChange: (focused) {
        if (focused && !_dockFocused) study.pinReply();
        setState(() => _dockFocused = focused);
      },
      child: TextFieldTapRegion(
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Keyed: the prompt coming and going must not rebuild the
              // field below it, which would drop the keyboard.
              if (hasPrompt) prompt(),
              Container(
                key: const ValueKey('dock row'),
                constraints: const BoxConstraints(minHeight: 64),
                decoration: BoxDecoration(
                  color: context.colors.paper,
                  border: Border(
                    top: BorderSide(
                      color: hasPrompt
                          ? Colors.transparent
                          : context.colors.rule,
                    ),
                  ),
                ),
                child: aligned(
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: DockRow(study: study, model: model),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final main = Column(
      children: [
        if (short)
          _ShortHeader(study: study)
        else if (layout.expanded)
          _ExpandedHeader(study: study),
        Expanded(key: const ValueKey('body'), child: body),
        // Short windows have no dock row under the page, only the words.
        // Not under the side sheet, which says it itself.
        if (short && hasPrompt && !study.askOpen) prompt(),
        if (!short) KeyedSubtree(key: const ValueKey('dock'), child: dock),
      ],
    );

    final lessonView = Stack(
      children: [
        Positioned.fill(
          child: SafeArea(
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
                Expanded(key: const ValueKey('lesson'), child: main),
                if (short) DockStrip(study: study, model: model),
              ],
            ),
          ),
        ),
        if (study.askOpen && short)
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width:
                math.max(constraints.maxWidth / 2, 280) +
                MediaQuery.paddingOf(context).right,
            child: ConversationDrawer(
              study: study,
              footer: true,
              side: true,
              tight: keyboard,
            ),
          ),
        if (study.noteOpen)
          Positioned.fill(child: NoteEditorOverlay(study: study)),
        if (study.outlineSheet && (!layout.expanded || short))
          Positioned.fill(child: OutlineSheet(study: study)),
      ],
    );
    if (!_speaks) return lessonView;
    return LineReader(
      button: (textMd) => SpeakerButton(study: study, textMd: textMd),
      child: lessonView,
    );
  }
}

/// Reports its child's height after layout.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onHeight, required super.child});
  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MeasuredBox(onHeight);

  @override
  void updateRenderObject(BuildContext context, _MeasuredBox renderObject) =>
      renderObject.onHeight = onHeight;
}

class _MeasuredBox extends RenderProxyBox {
  _MeasuredBox(this.onHeight);
  ValueChanged<double> onHeight;
  double? _last;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height == _last) return;
    _last = height;
    WidgetsBinding.instance.addPostFrameCallback((_) => onHeight(height));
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
    required this.top,
    required this.onScroll,
    required this.onMetrics,
    this.recap,
  });

  final StudyController study;
  final TimelineItem item;
  final double width;
  final bool margin;

  /// Room left over the page for the header.
  final double top;
  final bool Function(String, ScrollNotification) onScroll;
  final bool Function(String, ScrollMetrics, int) onMetrics;
  final Widget Function(Widget)? recap;

  @override
  State<_ItemPage> createState() => _ItemPageState();
}

class _ItemPageState extends State<_ItemPage> {
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: widget.study.scroll[itemId(widget.item)] ?? 0,
  );
  final _titleFocus = FocusNode(debugLabel: 'step title');
  late TimelineItem _item = widget.item;
  Timer? _saver;
  Size? _window;

  /// Frames left in which to hold the end after the window changed.
  int _holdEnd = 0;

  void _hold() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
      if (--_holdEnd > 0) _hold();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final id = itemId(widget.item);
      widget.study.scroll[id] = _scroll.offset;
      // Saved once scrolling stops, so that it survives being killed.
      _saver?.cancel();
      _saver = Timer(
        const Duration(milliseconds: 500),
        () => widget.study.saveScroll(id),
      );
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
    _saver?.cancel();
    _scroll.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    // Read before the new size is laid out.
    if (_window != null && _window != layout.size && _scroll.hasClients) {
      final at = _scroll.position;
      if (at.maxScrollExtent > 0 && at.pixels >= at.maxScrollExtent - 1) {
        // The header is measured again over the next frames.
        _holdEnd = 3;
        _hold();
      }
    }
    _window = layout.size;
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
        recap: widget.recap,
      ),
      TimelineItem_Stop(:final field0) => Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: column,
          child: ReviewStopView(
            study: study,
            stop: field0,
            titleFocus: _titleFocus,
            inset: inset,
            margin: widget.margin,
          ),
        ),
      ),
    };
    final total = widget.margin ? column + 24 + marginWidth : column;
    Widget page = SingleChildScrollView(
      controller: _scroll,
      // On touch, dragging or tapping the page puts the keyboard away.
      keyboardDismissBehavior: layout.pointer
          ? ScrollViewKeyboardDismissBehavior.manual
          : ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        0,
        16 + widget.top,
        0,
        layout.short ? 16 : 32,
      ),
      child: Align(
        alignment: widget.margin ? Alignment.topLeft : Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.only(left: widget.margin ? 32 : 0),
          child: SizedBox(
            width: total,
            child: DefaultTextStyle.merge(
              style: context.text.body,
              child: _ColumnWidth(
                column: column,
                top: widget.top,
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
    if (layout.pointer) {
      page = SelectionArea(child: page);
    } else {
      // A tap on anything that takes taps itself never arrives here.
      page = GestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        onTap: () {
          final focused = FocusManager.instance.primaryFocus;
          if (focused?.context?.findAncestorWidgetOfExactType<EditableText>() !=
              null) {
            focused!.unfocus();
          }
        },
        child: page,
      );
    }
    final id = itemId(widget.item);
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => widget.onMetrics(id, n.metrics, n.depth),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => widget.onScroll(id, n),
        child: page,
      ),
    );
  }
}

/// The reading column's width, for children that sit beside the margin.
class _ColumnWidth extends InheritedWidget {
  const _ColumnWidth({
    required this.column,
    required this.top,
    required super.child,
  });
  final double column;

  /// The height of the header lying over the page.
  final double top;

  @override
  bool updateShouldNotify(_ColumnWidth old) =>
      old.column != column || old.top != top;
}

/// Scrolls [context]'s widget to the top of the page, clear of the header.
void revealInPage(BuildContext context) {
  final box = context.findRenderObject();
  final position = Scrollable.maybeOf(context)?.position;
  if (box == null || position == null) return;
  final top = context.getInheritedWidgetOfExactType<_ColumnWidth>()!.top;
  final offset =
      (RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset -
              top -
              8)
          .clamp(position.minScrollExtent, position.maxScrollExtent);
  final motion = context.layout.motion(200);
  if (motion == Duration.zero) {
    position.jumpTo(offset);
  } else {
    position.animateTo(offset, duration: motion, curve: Curves.easeOut);
  }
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

/// The header's line, fullest first: a narrow row takes the first that fits.
List<String> spineMetas(StudyController study) {
  final step = study.anchorStep;
  if (study.item case TimelineItem_Stop(:final field0)) {
    final time = field0.complete ? 'done' : mins(field0.estMin);
    return [
      if (field0.place == StopPlace.start)
        'Before step 1 · $time'
      else
        'Review after step ${step.number} · $time',
      'Review · $time',
    ];
  }
  final at = '${step.number} of ${study.steps.length}';
  final span =
      '${clock(step.startMin)}–${clock(step.startMin + step.durationMin)}';
  final kind = kindName(step.kind);
  final pending = study.view.pendingReviewMin;
  final more = pending > 0 ? ' · +${mins(pending)} review' : '';
  return ['$at · $span · $kind$more', '$at · $kind$more', '$at$more', at];
}

String _fitting(BuildContext context, List<String> lines, BoxConstraints room) {
  for (final line in lines) {
    final painter = TextPainter(
      text: TextSpan(text: line, style: context.text.meta),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final fits = painter.width <= room.maxWidth;
    painter.dispose();
    if (fits) return line;
  }
  return lines.last;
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
                    child: LayoutBuilder(
                      builder: (context, room) => Text(
                        layout.largeText
                            ? spineMetas(study).first
                            : _fitting(context, spineMetas(study), room),
                        style: context.text.meta,
                        maxLines: layout.largeText ? null : 1,
                        overflow: layout.largeText
                            ? null
                            : TextOverflow.ellipsis,
                      ),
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
    final spine = Semantics(
      liveRegion: true,
      child: Tappable(
        onTap: () => _openOutline(context, study),
        label: _spineLabel(study),
        minHeight: 48,
        child: inner,
      ),
    );
    final replies = study.replyCount;
    if (replies == 0 || !widget.showMeta) return spine;
    final count = replies == 1 ? '1 reply' : '$replies replies';
    final link = Tappable(
      onTap: study.openDrawer,
      label: '$count, opens conversation',
      alignment: Alignment.bottomRight,
      child: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Text(
          count,
          style: context.text.meta.copyWith(color: context.colors.accent),
        ),
      ),
    );
    // At large text the meta line needs the full width.
    if (layout.largeText) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [spine, link],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(child: spine),
        link,
      ],
    );
  }
}

class _Menu extends StatelessWidget {
  const _Menu({required this.study});
  final StudyController study;

  @override
  Widget build(BuildContext context) => PopupMenuButton<void Function()>(
    tooltip: 'Lesson menu',
    icon: const Icon(Icons.more_vert),
    onSelected: (action) => action(),
    itemBuilder: (context) {
      final app = AppScope.of(context);
      PopupMenuItem<void Function()> item(String label, void Function() run) =>
          PopupMenuItem(value: run, child: Text(label));
      return [
        item('Outline', () => _openOutline(context, study)),
        PopupMenuItem(
          enabled: false,
          height: 32,
          child: Text('Pace', style: context.text.small),
        ),
        for (final (pace, label) in const [
          (Pace.withTeacher, 'With teacher'),
          (Pace.onMyOwn, 'On my own'),
        ])
          CheckedPopupMenuItem(
            checked: study.pace == pace,
            value: () {
              app.saveSettings(pace: pace);
              study.notify();
            },
            child: Text(label),
          ),
        const PopupMenuDivider(),
        item('Add note', study.openNote),
        if (study.stepNotes.isNotEmpty)
          for (final note in study.stepNotes)
            item(
              'Note: ${note.title.isEmpty ? note.bodyMd : note.title}',
              () => study.openNote(note),
            ),
        item('Lesson details', () => app.push(Screen.lecture, study.lectureId)),
        item(
          'Conversation',
          () => openTranscript(
            context,
            seriesId: study.seriesId,
            lectureId: study.lectureId,
            study: study,
          ),
        ),
        if (context.layout.keys)
          item('Keyboard shortcuts', () => showShortcuts(context)),
        if (study.usage case final usage? when usage.replies > 0) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            enabled: false,
            child: Text(
              'This lesson: ${lessonUsageLine(usage)}',
              style: context.text.small,
            ),
          ),
        ],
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
                  'Lesson ${study.view.number}, ${study.view.title}',
            ),
          ),
          _Menu(study: study),
        ],
      ),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: context.layout.margin),
        child: _SpineControl(study: study),
      ),
      const SizedBox(height: 6),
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
