/// A picture the learner brought, with its marks (R32.3, UX §7.12): zoom,
/// drawing a region by drag or by keyboard, and marks numbered in reading
/// order. It knows nothing of where the picture or the marks are kept.
library;

import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import 'picture.dart';
import 'picture_geometry.dart';
import 'rect_handles.dart';

const unreadablePicture = "This picture can't be shown on this device.";

/// One marked region, [rect] in fractions of the stored picture.
class PictureMark {
  const PictureMark({
    required this.id,
    required this.rect,
    this.note,
    this.pinned = false,
    this.number,
  });

  /// What it is called; its place in reading order without one.
  final int? number;

  final String id;
  final PageRect rect;

  /// The first words of the note on it, if there is one.
  final String? note;
  final bool pinned;
}

/// What can be done with a mark; a null action is not offered.
typedef MarkAction = (String, VoidCallback);

class PictureViewer extends StatefulWidget {
  const PictureViewer({
    super.key,
    required this.bytes,
    required this.description,
    this.turns = 0,
    this.marks = const [],
    this.selected,
    this.onSelect,
    this.onNewMark,
    this.actions,
    this.onNoteTap,
  });

  final Uint8List bytes;

  /// The picture's name for a screen reader, such as "Photo, added 3 January".
  final String description;

  /// Quarter turns clockwise.
  final int turns;
  final List<PictureMark> marks;

  /// The mark in hand, whose actions show.
  final String? selected;
  final ValueChanged<String?>? onSelect;

  /// A region was drawn; no marking is offered without it.
  final ValueChanged<PageRect>? onNewMark;

  final List<MarkAction> Function(PictureMark mark)? actions;
  final ValueChanged<PictureMark>? onNoteTap;

  @override
  State<PictureViewer> createState() => PictureViewerState();
}

class PictureViewerState extends State<PictureViewer> {
  final _view = TransformationController();
  final _focus = FocusNode(debugLabel: 'picture');

  bool _marking = false;

  /// The region being drawn, on the picture as turned.
  PageRect? _draft;
  (double, double)? _from;

  /// The picture as drawn at no zoom, and the room it is in.
  Size _size = Size.zero;
  Size _room = Size.zero;

  bool get marking => _marking;
  double get zoom => _view.value.getMaxScaleOnAxis();

  @override
  void didUpdateWidget(PictureViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final by = (widget.turns - oldWidget.turns) % 4;
    if (by == 0) return;
    // A region being drawn stays on the part of the picture it was on, and the
    // whole of the turned picture is shown.
    if (_draft case final draft?) _draft = turned(draft, by);
    _from = null;
    _view.value = Matrix4.identity();
  }

  void toggleMarking() => setState(() {
    _marking = !_marking;
    _draft = null;
  });

  /// **M**: a region in the middle, to be moved and sized with the arrows.
  void startMark() {
    if (widget.onNewMark == null) return;
    _focus.requestFocus();
    setState(() {
      _marking = true;
      _draft = const PageRect(left: .35, top: .4, width: .3, height: .2);
    });
  }

  void _keep() {
    final draft = _draft;
    if (draft == null) return;
    setState(() {
      _draft = null;
      _marking = false;
    });
    widget.onNewMark?.call(unturned(draft, widget.turns));
  }

  void _cancel() => setState(() {
    _draft = null;
    _marking = false;
  });

  /// Zooms about the middle of the view; 0 puts it back.
  void zoomBy(double factor) {
    if (factor == 0) {
      _view.value = Matrix4.identity();
      return;
    }
    final next = (zoom * factor).clamp(1.0, 8.0);
    final middle = _room.center(Offset.zero);
    final at = _view.toScene(middle);
    final shift = middle - at * next;
    Offset held(Offset o) => Offset(
      o.dx.clamp(_room.width * (1 - next), 0),
      o.dy.clamp(_room.height * (1 - next), 0),
    );
    final to = held(shift);
    _view.value = Matrix4.identity()
      ..translateByDouble(to.dx, to.dy, 0, 1)
      ..scaleByDouble(next, next, 1, 1);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final draft = _draft;
    if (draft != null) {
      const step = .02;
      final arrow = switch (key) {
        LogicalKeyboardKey.arrowLeft => (-step, 0.0),
        LogicalKeyboardKey.arrowRight => (step, 0.0),
        LogicalKeyboardKey.arrowUp => (0.0, -step),
        LogicalKeyboardKey.arrowDown => (0.0, step),
        _ => null,
      };
      if (arrow != null) {
        final resize = HardwareKeyboard.instance.isShiftPressed;
        setState(
          () => _draft = nudged(
            draft,
            dx: resize ? 0 : arrow.$1,
            dy: resize ? 0 : arrow.$2,
            dw: resize ? arrow.$1 : 0,
            dh: resize ? arrow.$2 : 0,
            minWidth: 24 / zoom / _size.width,
            minHeight: 24 / zoom / _size.height,
          ),
        );
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter) {
        _keep();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.escape) {
      if (draft != null || _marking) {
        _cancel();
      } else if (widget.selected != null) {
        widget.onSelect?.call(null);
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.keyM && widget.onNewMark != null) {
      startMark();
    } else if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      zoomBy(1.25);
    } else if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      zoomBy(.8);
    } else if (key == LogicalKeyboardKey.digit0) {
      zoomBy(0);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  (double, double) _at(Offset local) =>
      (local.dx / _size.width, local.dy / _size.height);

  void _begin(Offset local) {
    _focus.requestFocus();
    _from = _at(local);
    widget.onSelect?.call(null);
  }

  void _stretch(Offset local) {
    final from = _from;
    if (from == null) return;
    setState(
      () => _draft = between(
        from,
        _at(local),
        minWidth: 24 / zoom / _size.width,
        minHeight: 24 / zoom / _size.height,
      ),
    );
  }

  /// The pointer is up: what was drawn can now be kept.
  void _drawn() {
    if (_from == null) return;
    setState(() => _from = null);
  }

  /// A mouse or pen drags a region straight out; a finger holds first, so that
  /// it can still move the picture.
  Map<Type, GestureRecognizerFactory> get _drawing => {
    PanGestureRecognizer:
        GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
          () => PanGestureRecognizer(
            supportedDevices: {
              PointerDeviceKind.mouse,
              PointerDeviceKind.stylus,
            },
          )..dragStartBehavior = DragStartBehavior.down,
          (r) => r
            ..onStart = ((d) => _begin(d.localPosition))
            ..onUpdate = ((d) => _stretch(d.localPosition))
            ..onEnd = ((_) => _drawn())
            ..onCancel = _drawn,
        ),
    LongPressGestureRecognizer:
        GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(
            supportedDevices: {PointerDeviceKind.touch},
          ),
          (r) => r
            ..onLongPressStart = ((d) {
              _begin(d.localPosition);
              _stretch(d.localPosition);
            })
            ..onLongPressMoveUpdate = ((d) => _stretch(d.localPosition))
            ..onLongPressEnd = ((_) => _drawn())
            ..onLongPressCancel = _drawn,
        ),
  };

  @override
  void dispose() {
    _view.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final order = readingOrder([
      for (final m in widget.marks) turned(m.rect, widget.turns),
    ]);
    final numbered = [
      for (final (i, at) in order.indexed)
        (widget.marks[at].number ?? i + 1, widget.marks[at]),
    ];
    final inHand = numbered
        .where((m) => m.$2.id == widget.selected)
        .firstOrNull;
    return Focus(
      focusNode: _focus,
      onKeyEvent: _key,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ColoredBox(
              color: context.colors.sunken,
              child: Picture(
                bytes: widget.bytes,
                failed: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(unreadablePicture, style: context.text.label),
                  ),
                ),
                builder: (context, image) => _stage(context, image, numbered),
              ),
            ),
          ),
          if (widget.onNewMark != null || widget.actions != null)
            _barSlot(context, inHand),
        ],
      ),
    );
  }

  /// The bar under the picture. Its room is kept whether or not there is one,
  /// so that the picture never moves under a pointer that is drawing on it.
  Widget _barSlot(BuildContext context, (int, PictureMark)? inHand) {
    final hint = _Bar(
      label: context.layout.pointer
          ? 'Drag on the picture to mark a part'
          : 'Press and hold, then drag, to mark a part',
      actions: [('Cancel', _cancel)],
    );
    final fresh = _Bar(
      label: 'New mark',
      actions: [('Keep mark', _keep), ('Cancel', _cancel)],
    );
    // Not while the drag that draws it is still going on.
    final drawn = _draft != null && _from == null;
    final held = !drawn && _draft == null && widget.actions != null
        ? inHand
        : null;
    // The tallest of these is the room kept; the words of a mark's own bar are
    // stood in for until there is one.
    final ofMark = _Bar(
      label: 'Mark ${held?.$1 ?? 1}',
      actions: held == null
          ? [
              ('Ask about this', _cancel),
              ('Add a note', _cancel),
              ('Remove', _cancel),
            ]
          : widget.actions!(held.$2),
    );
    return ColoredBox(
      color: context.colors.sunken,
      child: IndexedStack(
        sizing: StackFit.passthrough,
        index: drawn
            ? 2
            : held != null
            ? 3
            : _marking
            ? 1
            : 0,
        children: [const SizedBox.shrink(), hint, fresh, ofMark],
      ),
    );
  }

  Widget _stage(
    BuildContext context,
    ui.Image image,
    List<(int, PictureMark)> numbered,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      _room = constraints.biggest;
      _size = fitted(TurnedImage.sizeOf(image, widget.turns), _room);
      return Listener(
        onPointerDown: (_) => _focus.requestFocus(),
        child: InteractiveViewer(
          transformationController: _view,
          maxScale: 8,
          // With a mouse, a drag draws while marking; a finger still pans.
          panEnabled: !(_marking && context.layout.pointer),
          child: Center(
            child: SizedBox(
              key: const ValueKey('picture stage'),
              width: _size.width,
              height: _size.height,
              child: ListenableBuilder(
                listenable: _view,
                builder: (context, _) => _layers(image, numbered),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _layers(ui.Image image, List<(int, PictureMark)> numbered) => Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned.fill(
        child: Semantics(
          container: true,
          image: true,
          label: widget.description,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: () => widget.onSelect?.call(null),
            child: TurnedImage(image, turns: widget.turns),
          ),
        ),
      ),
      for (final (number, mark) in numbered) ..._mark(number, mark),
      if (_marking && widget.onNewMark != null)
        Positioned.fill(
          child: RawGestureDetector(
            key: const ValueKey('drawing'),
            behavior: HitTestBehavior.translucent,
            excludeFromSemantics: true,
            gestures: _drawing,
          ),
        ),
      if (_draft case final draft?)
        Positioned.fill(
          child: RectHandles(
            size: _size,
            rect: draft,
            scale: zoom,
            onChanged: (r) => setState(() => _draft = r),
          ),
        ),
    ],
  );

  List<Widget> _mark(int number, PictureMark mark) {
    final r = turned(mark.rect, widget.turns);
    final box = Rect.fromLTWH(
      r.left * _size.width,
      r.top * _size.height,
      r.width * _size.width,
      r.height * _size.height,
    );
    final scale = zoom;
    final selected = mark.id == widget.selected;
    final badge = 24 / scale;
    void select() {
      _focus.requestFocus();
      widget.onSelect?.call(mark.id);
    }

    final note = mark.note;
    // Outside the corner, so that it hides none of what was marked: above it,
    // else beside it, and inside only for a mark that fills the picture.
    final above = box.top >= badge;
    final left = !above && box.left >= badge;
    final at = above
        ? Offset(box.left, box.top - badge)
        : left
        ? Offset(box.left - badge, box.top)
        : box.topLeft;
    return [
      Positioned.fromRect(
        rect: box,
        child: Semantics(
          container: true,
          button: true,
          selected: selected,
          label: [
            'Mark $number',
            placeWords(r),
            if (mark.pinned) 'pinned',
            if (note != null) 'note: $note',
          ].join(', '),
          onTap: select,
          customSemanticsActions: {
            for (final (label, run)
                in widget.actions?.call(mark) ?? const <MarkAction>[])
              CustomSemanticsAction(label: label): run,
          },
          child: Focus(
            onKeyEvent: (_, event) {
              final key = event.logicalKey;
              if (event is! KeyDownEvent ||
                  (key != LogicalKeyboardKey.enter &&
                      key != LogicalKeyboardKey.space)) {
                return KeyEventResult.ignored;
              }
              select();
              return KeyEventResult.handled;
            },
            child: Builder(
              builder: (context) => GestureDetector(
                key: ValueKey('mark ${mark.id}'),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: select,
                child: MarkBorder(
                  width:
                      (selected || Focus.of(context).hasFocus ? 3 : 2) / scale,
                  fill: mark.pinned ? const Color(0x26FFC83C) : null,
                ),
              ),
            ),
          ),
        ),
      ),
      Positioned(
        left: at.dx,
        top: at.dy,
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: Container(
              constraints: BoxConstraints(minWidth: badge),
              height: badge,
              padding: EdgeInsets.symmetric(horizontal: 4 / scale),
              color: markGreen,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '$number',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      color: markHalo,
                      fontSize: 14 / scale,
                      fontWeight: FontWeight.w700,
                      height: 1,
                    ),
                  ),
                  if (mark.pinned)
                    Icon(Icons.push_pin, size: 14 / scale, color: markHalo),
                ],
              ),
            ),
          ),
        ),
      ),
      // The note sign of the paper reader, at the other corner.
      if (note != null)
        Positioned(
          left: box.right - badge,
          top: above ? box.top - badge : box.top,
          width: badge,
          height: badge,
          child: Semantics(
            button: true,
            label: 'Note on mark $number',
            onTap: () => widget.onNoteTap?.call(mark),
            child: GestureDetector(
              key: ValueKey('mark note ${mark.id}'),
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: () => widget.onNoteTap?.call(mark),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: markHalo,
                  borderRadius: BorderRadius.circular(4 / scale),
                ),
                child: Icon(
                  Icons.sticky_note_2_outlined,
                  size: 20 / scale,
                  color: markGreen,
                ),
              ),
            ),
          ),
        ),
    ];
  }
}

/// What is in hand and what can be done with it, under the picture so that it
/// never covers what was marked.
class _Bar extends StatelessWidget {
  const _Bar({required this.label, required this.actions});
  final String label;
  final List<MarkAction> actions;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    child: Container(
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: Border(top: BorderSide(color: context.colors.rule)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: LayoutBuilder(
        builder: (context, room) => Padding(
          // A small phone has no width to spare around the words.
          padding: EdgeInsets.symmetric(
            horizontal: room.maxWidth < 380 ? 4 : 12,
          ),
          child: Wrap(
            spacing: room.maxWidth < 380 ? 0 : 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Padding(
                padding: EdgeInsets.only(right: room.maxWidth < 380 ? 2 : 8),
                child: Text(label, style: context.text.label),
              ),
              for (final (label, run) in actions)
                // On a phone the bar keeps to one row.
                if (label == 'Remove' && room.maxWidth < 420)
                  AppIconButton(
                    Icons.delete_outline,
                    label: label,
                    onPressed: run,
                  )
                else
                  AppButton(label, onPressed: run),
            ],
          ),
        ),
      ),
    ),
  );
}
