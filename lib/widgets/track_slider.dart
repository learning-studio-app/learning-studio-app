import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';

/// A slider that owns all its pixels. Use it rather than Material's `Slider`,
/// whose value indicator lives in an `OverlayPortal`: on Flutter 3.47 that can
/// send references to semantics nodes that were never sent, and iOS then drops
/// the whole accessibility tree until relaunch (flutter/flutter#194541).
class TrackSlider extends StatefulWidget {
  const TrackSlider({
    super.key,
    required this.label,
    required this.value,
    required this.max,
    required this.format,
    required this.onChanged,
    this.divisions,
  });

  final String label;
  final double value;
  final double max;
  final int? divisions;

  /// The value as it is read out.
  final String Function(double value) format;

  /// `null` disables the slider.
  final ValueChanged<double>? onChanged;

  @override
  State<TrackSlider> createState() => _TrackSliderState();
}

class _TrackSliderState extends State<TrackSlider> {
  static const _inset = 12.0;

  final _node = FocusNode();
  bool _focus = false;

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  double get _step => widget.max / (widget.divisions ?? 20);

  double _snap(double v) {
    final clamped = v.clamp(0.0, widget.max);
    return widget.divisions == null
        ? clamped
        : (clamped / _step).round() * _step;
  }

  void _set(double v) {
    final next = _snap(v);
    if (next != widget.value) widget.onChanged?.call(next);
  }

  void _at(double x) {
    final width = context.size!.width - 2 * _inset;
    if (width > 0) _set((x - _inset) / width * widget.max);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final enabled = widget.onChanged != null;
    final value = widget.value;
    void up() => _set(value + _step);
    void down() => _set(value - _step);
    return Semantics(
      container: true,
      slider: true,
      label: widget.label,
      enabled: enabled,
      focused: _node.hasFocus,
      value: widget.format(value),
      increasedValue: widget.format(_snap(value + _step)),
      decreasedValue: widget.format(_snap(value - _step)),
      onIncrease: enabled ? up : null,
      onDecrease: enabled ? down : null,
      child: FocusableActionDetector(
        focusNode: _node,
        enabled: enabled,
        includeFocusSemantics: false,
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        onFocusChange: (_) => setState(() {}),
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowRight): _Move(1),
          SingleActivator(LogicalKeyboardKey.arrowUp): _Move(1),
          SingleActivator(LogicalKeyboardKey.arrowLeft): _Move(-1),
          SingleActivator(LogicalKeyboardKey.arrowDown): _Move(-1),
        },
        actions: {
          _Move: CallbackAction<_Move>(
            onInvoke: (i) => i.by > 0 ? up() : down(),
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapUp: enabled ? (d) => _at(d.localPosition.dx) : null,
          onHorizontalDragStart: enabled
              ? (d) => _at(d.localPosition.dx)
              : null,
          onHorizontalDragUpdate: enabled
              ? (d) => _at(d.localPosition.dx)
              : null,
          child: SizedBox(
            height: 48,
            width: double.infinity,
            child: CustomPaint(
              painter: _Track(
                at: widget.max <= 0 ? 0 : (value / widget.max).clamp(0, 1),
                divisions: widget.divisions,
                active: enabled ? c.accent : c.ruleStrong,
                inactive: c.rule,
                halo: _focus ? c.accentTint : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Move extends Intent {
  const _Move(this.by);
  final int by;
}

class _Track extends CustomPainter {
  const _Track({
    required this.at,
    required this.divisions,
    required this.active,
    required this.inactive,
    required this.halo,
  });

  final double at;
  final int? divisions;
  final Color active;
  final Color inactive;
  final Color? halo;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = _TrackSliderState._inset;
    final y = size.height / 2;
    final width = size.width - 2 * inset;
    final thumb = Offset(inset + width * at, y);
    final line = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(inset, y),
      Offset(inset + width, y),
      line..color = inactive,
    );
    canvas.drawLine(Offset(inset, y), thumb, line..color = active);
    for (var i = 0; i <= (divisions ?? -1); i++) {
      final x = inset + width * i / divisions!;
      canvas.drawCircle(Offset(x, y), 1.5, Paint()..color = active);
    }
    if (halo != null) canvas.drawCircle(thumb, inset, Paint()..color = halo!);
    canvas.drawCircle(thumb, 8, Paint()..color = active);
  }

  @override
  bool shouldRepaint(_Track old) =>
      old.at != at ||
      old.divisions != divisions ||
      old.active != active ||
      old.inactive != inactive ||
      old.halo != halo;
}
