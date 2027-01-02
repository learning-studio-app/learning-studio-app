import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/ast.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_math_fork/tex.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/context.dart';
import '../../theme/theme.dart';

/// One formula, typeset on the device (R33.1, UX §7.13).
///
/// The core finds the maths and says what it reads as; this only draws it.
/// When it cannot be drawn the source shows as typed, in the code style.
class MathView extends StatefulWidget {
  const MathView(
    this.source, {
    super.key,
    this.display = false,
    this.spoken,
    this.asTyped,
    this.style,
  });

  /// The LaTeX between the delimiters.
  final String source;

  /// A row of its own, centred, scrolling sideways when wider than the column.
  final bool display;

  /// The core's `math_to_speech`; the source is read when it is null.
  final String? spoken;

  /// What shows when it cannot be drawn: the source with the delimiters that
  /// were typed. Defaults to dollar signs.
  final String? asTyped;

  /// The style of the words around it; the theme's when null.
  final TextStyle? style;

  /// What copying gives: the source between `$` or `$$`.
  static String latex(String source, {bool display = false}) =>
      display ? '\$\$$source\$\$' : '\$$source\$';

  /// An inline formula as a span of a paragraph, sitting on its baseline.
  ///
  /// A paragraph scales its widgets by the text size itself, so the formula
  /// inside must not scale a second time.
  static InlineSpan span(
    String source, {
    required TextStyle style,
    String? spoken,
    String? asTyped,
    Key? key,
  }) => WidgetSpan(
    alignment: PlaceholderAlignment.baseline,
    baseline: TextBaseline.alphabetic,
    style: style,
    child: Builder(
      builder: (context) => MediaQuery.withNoTextScaling(
        child: MathView(
          source,
          key: key,
          style: style,
          spoken: spoken,
          asTyped: asTyped,
        ),
      ),
    ),
  );

  @override
  State<MathView> createState() => _MathViewState();
}

class _MathViewState extends State<MathView> {
  SyntaxTree? _tree;
  ParseException? _error;

  /// The drawing, kept while nothing about it changes, so a reply that is
  /// still streaming does not draw its earlier formulas again.
  Widget? _drawn;
  TextStyle? _drawnStyle;

  final _scroll = ScrollController();
  bool _before = false;
  bool _after = false;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _parse();
  }

  @override
  void didUpdateWidget(MathView old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) _parse();
    if (old.source != widget.source ||
        old.display != widget.display ||
        old.asTyped != widget.asTyped) {
      _drawn = null;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _parse() {
    _tree = null;
    _error = null;
    try {
      _tree = SyntaxTree(
        greenRoot: TexParser(
          forDrawing(widget.source),
          // Quiet: what a model writes is not ours to warn about.
          const TexParserSettings(strict: Strict.ignore),
        ).parse(),
      );
    } on ParseException catch (e) {
      _error = e;
    } on Object catch (e) {
      _error = ParseException('$e');
    }
  }

  TextStyle _style(BuildContext context) {
    final base = widget.style ?? context.text.body;
    final size = base.fontSize ?? 16;
    return TextStyle(
      fontSize: MediaQuery.textScalerOf(context).scale(size),
      color: base.color ?? context.colors.ink,
      fontWeight: FontWeight.normal,
    );
  }

  Widget _asCode(BuildContext context) {
    final base = widget.style ?? context.text.body;
    return Text(
      widget.asTyped ?? MathView.latex(widget.source, display: widget.display),
      style: base.copyWith(
        fontFamily: monoFamily,
        fontFamilyFallback: const [mathFamily],
        fontSize: (base.fontSize ?? 16) * .88,
        backgroundColor: context.colors.sunken,
        fontVariations: const [],
      ),
    );
  }

  bool _measured(ScrollMetrics m) {
    final before = m.extentBefore > .5;
    final after = m.extentAfter > .5;
    if (before != _before || after != _after) {
      // The metrics arrive during layout.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _before = before;
          _after = after;
        });
      });
    }
    return false;
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !_scroll.hasClients) {
      return KeyEventResult.ignored;
    }
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -40.0,
      LogicalKeyboardKey.arrowRight => 40.0,
      _ => null,
    };
    if (step == null) return KeyEventResult.ignored;
    final p = _scroll.position;
    _scroll.jumpTo((p.pixels + step).clamp(0.0, p.maxScrollExtent));
    return KeyEventResult.handled;
  }

  Future<void> _menu(Offset at) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final point = overlay.globalToLocal(at);
    final copy = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        point & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: MathView.latex(widget.source, display: widget.display),
          child: const Text('Copy as LaTeX'),
        ),
        if (widget.spoken case final spoken?)
          PopupMenuItem(value: spoken, child: const Text('Copy as text')),
      ],
    );
    if (copy != null) await Clipboard.setData(ClipboardData(text: copy));
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return _asCode(context);
    final style = _style(context);
    if (_drawn == null || style != _drawnStyle) {
      // A tree keeps what it built and does not always build again for a new
      // size or colour, so a tree is drawn in one style only.
      if (_drawnStyle != null) _parse();
      _drawnStyle = style;
      _drawn = Math(
        key: UniqueKey(),
        ast: _tree,
        mathStyle: widget.display ? MathStyle.display : MathStyle.text,
        textStyle: style,
        textScaleFactor: 1,
        onErrorFallback: (_) => Builder(builder: _asCode),
      );
    }

    Widget child = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _measured(n.metrics),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) => _measured(n.metrics),
        child: Scrollable(
          controller: _scroll,
          axisDirection: AxisDirection.right,
          // Its glyphs are not text to select one by one: the formula is
          // selected whole, outside.
          viewportBuilder: (context, offset) => SelectionContainer.disabled(
            child: _Sideways(
              offset: offset,
              fontSize: style.fontSize!,
              child: _drawn!,
            ),
          ),
        ),
      ),
    );
    if (_before || _after) {
      child = ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) {
          final edge = (24 / rect.width).clamp(0.0, .5);
          const solid = Color(0xFF000000);
          const clear = Color(0x00000000);
          return LinearGradient(
            colors: [
              _before ? clear : solid,
              solid,
              solid,
              _after ? clear : solid,
            ],
            stops: [0, edge, 1 - edge, 1],
          ).createShader(rect);
        },
        child: child,
      );
    }
    child = _Selected(
      text: MathView.latex(widget.source, display: widget.display),
      registrar: SelectionContainer.maybeOf(context),
      color:
          DefaultSelectionStyle.of(context).selectionColor ??
          Theme.of(context).colorScheme.primary.withValues(alpha: .3),
      child: child,
    );
    child = Semantics(
      container: true,
      label: widget.spoken ?? widget.source,
      hint: 'maths',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPressStart: (d) => unawaited(_menu(d.globalPosition)),
        onSecondaryTapUp: (d) => unawaited(_menu(d.globalPosition)),
        child: child,
      ),
    );
    if (!widget.display) return child;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Align(
        heightFactor: 1,
        child: Focus(
          // Only a formula that scrolls is a stop for the keyboard.
          canRequestFocus: _before || _after,
          skipTraversal: !(_before || _after),
          onKeyEvent: _key,
          onFocusChange: (v) => setState(() => _focused = v),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border.all(
                color: _focused
                    ? context.colors.accent
                    : const Color(0x00000000),
                width: 2,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// What the drawing library lacks, said another way: `gathered` is a centred
/// column, the numbered environments lose their numbers.
@visibleForTesting
String forDrawing(String source) {
  if (!source.contains(r'\begin{')) return source;
  final out = StringBuffer();
  final open = <(String, int)>[];
  var braces = 0;
  final token = RegExp(
    r'\\(begin|end)\s*\{([a-zA-Z]+\*?)\}|\\\\(\*?\s*\[[^\]]*\])?|\\.|[{}]',
    dotAll: true,
  );
  var at = 0;
  bool rowFollows(int from) =>
      !source.substring(from).trimLeft().startsWith(r'\end');
  for (final m in token.allMatches(source)) {
    out.write(source.substring(at, m.start));
    at = m.end;
    final all = m[0]!;
    final name = m[2];
    if (name != null) {
      final begin = m[1] == 'begin';
      if (begin) {
        open.add((name, braces));
      } else if (open.isNotEmpty) {
        open.removeLast();
      }
      switch (name) {
        case 'equation' || 'equation*':
          break;
        case 'align' || 'align*':
          out.write('\\${m[1]}{aligned}');
        case 'gather' || 'gather*' || 'gathered':
          out.write(begin ? r'\begin{array}{c}\displaystyle ' : r'\end{array}');
        default:
          out.write(all);
      }
      continue;
    }
    if (all == '{') braces++;
    if (all == '}') braces--;
    out.write(all);
    if (all.startsWith(r'\\') &&
        open.isNotEmpty &&
        open.last.$1.startsWith('gather') &&
        open.last.$2 == braces &&
        rowFollows(m.end)) {
      out.write(r'\displaystyle ');
    }
  }
  out.write(source.substring(at));
  return out.toString();
}

/// A formula that scrolls sideways when it is wider than its room.
///
/// `SingleChildScrollView` would do, but it does not say where the baseline is,
/// and a formula in a line of words has to sit on theirs.
///
/// It also answers the questions of layouts that ask for sizes before laying
/// out (a dialog, a table): the drawing library measures roots, braces and
/// brackets while it lays out, and throws if asked for an intrinsic size.
class _Sideways extends SingleChildRenderObjectWidget {
  const _Sideways({
    required this.offset,
    required this.fontSize,
    required super.child,
  });

  final ViewportOffset offset;
  final double fontSize;

  @override
  _RenderSideways createRenderObject(BuildContext context) =>
      _RenderSideways(offset, fontSize);

  @override
  void updateRenderObject(BuildContext context, _RenderSideways renderObject) {
    renderObject
      ..offset = offset
      ..fontSize = fontSize;
  }
}

class _RenderSideways extends RenderProxyBox {
  _RenderSideways(this._offset, this._fontSize);

  double _fontSize;
  set fontSize(double value) {
    if (value == _fontSize) return;
    _fontSize = value;
    _laidOut = null;
    markNeedsLayout();
  }

  /// The drawing's own size, once it has been laid out.
  Size? _laidOut;
  bool _guessed = false;

  @override
  set child(RenderBox? value) {
    _laidOut = null;
    super.child = value;
  }

  Size get _known {
    if (_laidOut case final size?) return size;
    _guessed = true;
    return Size(_fontSize * 4, _fontSize * 1.5);
  }

  ViewportOffset _offset;
  set offset(ViewportOffset value) {
    if (value == _offset) return;
    if (attached) _offset.removeListener(_moved);
    _offset = value;
    if (attached) _offset.addListener(_moved);
    markNeedsLayout();
  }

  final _clip = LayerHandle<ClipRectLayer>();

  void _moved() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _offset.addListener(_moved);
  }

  @override
  void detach() {
    _offset.removeListener(_moved);
    super.detach();
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  BoxConstraints _free(BoxConstraints c) =>
      BoxConstraints(maxHeight: c.maxHeight);

  Offset get _shift => Offset(-_offset.pixels, 0);

  @override
  void performLayout() {
    child!.layout(_free(constraints), parentUsesSize: true);
    size = constraints.constrain(child!.size);
    _laidOut = child!.size;
    if (_guessed) {
      // Whoever was given the guess asks again, now that the size is known.
      _guessed = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (attached) markNeedsLayout();
      });
    }
    _offset.applyViewportDimension(size.width);
    _offset.applyContentDimensions(
      0,
      (child!.size.width - size.width).clamp(0.0, double.infinity),
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(_known);

  /// It can scroll, so a table may give it less than it would like.
  @override
  double computeMinIntrinsicWidth(double height) =>
      _known.width < 48 ? _known.width : 48;

  @override
  double computeMaxIntrinsicWidth(double height) => _known.width;

  @override
  double computeMinIntrinsicHeight(double width) => _known.height;

  @override
  double computeMaxIntrinsicHeight(double width) => _known.height;

  /// A guess, for the layouts that ask before laying out: the drawing cannot
  /// say without being laid out.
  @override
  double? computeDryBaseline(
    covariant BoxConstraints constraints,
    TextBaseline baseline,
  ) => computeDryLayout(constraints).height * .75;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child!.size.width <= size.width) {
      _clip.layer = null;
      context.paintChild(child!, offset + _shift);
      return;
    }
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (context, offset) => context.paintChild(child!, offset + _shift),
      oldLayer: _clip.layer,
    );
  }

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) =>
      transform.translateByDouble(_shift.dx, 0, 0, 1);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: _shift,
        position: position,
        hitTest: (result, at) => child!.hitTest(result, position: at),
      );
}

/// A widget that a selection takes whole and copies as [text].
class _Selected extends SingleChildRenderObjectWidget {
  const _Selected({
    required this.text,
    required this.registrar,
    required this.color,
    required super.child,
  });

  final String text;
  final SelectionRegistrar? registrar;
  final Color color;

  @override
  _RenderSelected createRenderObject(BuildContext context) =>
      _RenderSelected(text, color)..registrar = registrar;

  @override
  void updateRenderObject(BuildContext context, _RenderSelected renderObject) {
    renderObject
      ..text = text
      ..color = color
      ..registrar = registrar;
  }
}

class _RenderSelected extends RenderProxyBox
    with Selectable, SelectionRegistrant {
  _RenderSelected(this._text, this._color);

  static const _none = SelectionGeometry(
    status: SelectionStatus.none,
    hasContent: true,
  );

  final _listeners = <VoidCallback>{};
  SelectionGeometry _value = _none;
  Offset? _start;
  Offset? _end;
  LayerLink? _startHandle;
  LayerLink? _endHandle;

  String _text;
  set text(String value) => _text = value;

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  @override
  SelectionGeometry get value => _value;

  @override
  void addListener(VoidCallback listener) => _listeners.add(listener);

  @override
  void removeListener(VoidCallback listener) => _listeners.remove(listener);

  bool get _selected => _value.status != SelectionStatus.none;

  Rect get _rect => Offset.zero & size;

  void _update() {
    final start = _start;
    final end = _end;
    var next = _none;
    if (start != null &&
        end != null &&
        !_rect.intersect(Rect.fromPoints(start, end)).isEmpty) {
      final reversed =
          start.dy > end.dy || (start.dy == end.dy && start.dx > end.dx);
      final left = SelectionPoint(
        localPosition: Offset(0, size.height),
        lineHeight: size.height,
        handleType: TextSelectionHandleType.left,
      );
      final right = SelectionPoint(
        localPosition: Offset(size.width, size.height),
        lineHeight: size.height,
        handleType: TextSelectionHandleType.right,
      );
      next = SelectionGeometry(
        status: SelectionStatus.uncollapsed,
        hasContent: true,
        startSelectionPoint: reversed ? right : left,
        endSelectionPoint: reversed ? left : right,
        selectionRects: [_rect],
      );
    }
    if (next == _value) return;
    _value = next;
    markNeedsPaint();
    for (final listener in _listeners.toList()) {
      listener();
    }
  }

  void _all() {
    _start = Offset.zero;
    _end = Offset(size.width, size.height);
  }

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) {
    var result = SelectionResult.none;
    switch (event.type) {
      case SelectionEventType.startEdgeUpdate:
      case SelectionEventType.endEdgeUpdate:
        final edge = event as SelectionEdgeUpdateEvent;
        final point = globalToLocal(edge.globalPosition);
        final held = SelectionUtils.adjustDragOffset(_rect, point);
        if (event.type == SelectionEventType.startEdgeUpdate) {
          _start = held;
        } else {
          _end = held;
        }
        result = SelectionUtils.getResultBasedOnRect(_rect, point);
      case SelectionEventType.clear:
        _start = _end = null;
      case SelectionEventType.selectAll:
        _all();
      case SelectionEventType.selectWord:
      case SelectionEventType.selectParagraph:
        final Offset at = event is SelectWordSelectionEvent
            ? event.globalPosition
            : (event as SelectParagraphSelectionEvent).globalPosition;
        result = SelectionUtils.getResultBasedOnRect(_rect, globalToLocal(at));
        if (result == SelectionResult.end) _all();
      case SelectionEventType.granularlyExtendSelection:
        final extend = event as GranularlyExtendSelectionEvent;
        _all();
        result = extend.forward
            ? SelectionResult.next
            : SelectionResult.previous;
      case SelectionEventType.directionallyExtendSelection:
        final extend = event as DirectionallyExtendSelectionEvent;
        _all();
        result = switch (extend.direction) {
          SelectionExtendDirection.previousLine ||
          SelectionExtendDirection.backward => SelectionResult.previous,
          _ => SelectionResult.next,
        };
    }
    _update();
    return result;
  }

  @override
  SelectedContent? getSelectedContent() =>
      _selected ? SelectedContent(plainText: _text) : null;

  @override
  SelectedContentRange? getSelection() => _selected
      ? SelectedContentRange(startOffset: 0, endOffset: contentLength)
      : null;

  @override
  int get contentLength => _text.length;

  @override
  List<Rect> get boundingBoxes => [_rect];

  @override
  void pushHandleLayers(LayerLink? startHandle, LayerLink? endHandle) {
    if (_startHandle == startHandle && _endHandle == endHandle) return;
    _startHandle = startHandle;
    _endHandle = endHandle;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_selected) {
      context.canvas.drawRect(_rect.shift(offset), Paint()..color = _color);
    }
    super.paint(context, offset);
    if (_startHandle case final link? when _value.startSelectionPoint != null) {
      context.pushLayer(
        LeaderLayer(
          link: link,
          offset: offset + _value.startSelectionPoint!.localPosition,
        ),
        (c, o) {},
        Offset.zero,
      );
    }
    if (_endHandle case final link? when _value.endSelectionPoint != null) {
      context.pushLayer(
        LeaderLayer(
          link: link,
          offset: offset + _value.endSelectionPoint!.localPosition,
        ),
        (c, o) {},
        Offset.zero,
      );
    }
  }
}
