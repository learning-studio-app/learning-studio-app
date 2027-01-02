import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../theme/theme.dart';
import 'markdown/inline.dart';
import 'markdown/maths.dart';

/// The one focusable, tappable surface: focus ring, hover tint, no ripple.
class Tappable extends StatefulWidget {
  const Tappable({
    super.key,
    required this.child,
    required this.onTap,
    this.label,
    this.hint,
    this.selected,
    this.checked,
    this.inGroup = false,
    this.expandedState,
    this.tooltip,
    this.onMenu,
    this.minHeight = 48,
    this.minWidth = 48,
    this.focusNode,
    this.autofocus = false,
    this.radius = 4,
    this.background,
    this.alignment = Alignment.centerLeft,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// Replaces the child's semantics when set.
  final String? label;
  final String? hint;
  final bool? selected;
  final bool? checked;
  final bool inGroup;
  final bool? expandedState;
  final String? tooltip;
  final VoidCallback? onMenu;
  final double minHeight;
  final double minWidth;
  final FocusNode? focusNode;
  final bool autofocus;
  final double radius;
  final Color? background;
  final Alignment alignment;

  @override
  State<Tappable> createState() => _TappableState();
}

class _TappableState extends State<Tappable> {
  bool _focus = false;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final enabled = widget.onTap != null;
    Widget child = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: widget.minHeight,
        minWidth: widget.minWidth,
      ),
      child: Align(
        alignment: widget.alignment,
        widthFactor: 1,
        heightFactor: 1,
        child: widget.child,
      ),
    );
    child = DecoratedBox(
      decoration: BoxDecoration(
        color: _hover && enabled && widget.background == null
            ? c.sunken
            : widget.background,
        borderRadius: BorderRadius.circular(widget.radius),
      ),
      child: CustomPaint(
        foregroundPainter: _focus ? _Ring(c.accent, widget.radius) : null,
        child: child,
      ),
    );
    child = FocusableActionDetector(
      enabled: enabled,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onShowFocusHighlight: (v) => setState(() => _focus = v),
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => widget.onTap?.call(),
        ),
        ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
          onInvoke: (_) => widget.onTap?.call(),
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: widget.onTap,
        onLongPress: widget.onMenu,
        onSecondaryTap: widget.onMenu,
        child: child,
      ),
    );
    child = Semantics(
      container: true,
      button: widget.checked == null,
      enabled: enabled,
      // A name holds no delimiters (R33.1).
      label: switch (widget.label) {
        final label? => plainLabel(context, label),
        null => null,
      },
      hint: widget.hint,
      selected: widget.selected,
      checked: widget.checked,
      inMutuallyExclusiveGroup: widget.inGroup ? true : null,
      expanded: widget.expandedState,
      onTap: widget.onTap,
      onLongPress: widget.onMenu,
      excludeSemantics: widget.label != null,
      child: child,
    );
    // The child's text is the button's name.
    if (widget.label == null) child = MergeSemantics(child: child);
    if (widget.tooltip != null && context.layout.pointer) {
      child = Tooltip(
        message: plainLabel(context, widget.tooltip!),
        excludeFromSemantics: true,
        child: child,
      );
    }
    return child;
  }
}

class _Ring extends CustomPainter {
  _Ring(this.color, this.radius);
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).inflate(2),
        Radius.circular(radius + 2),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_Ring old) => old.color != color;
}

enum ButtonKind { filled, outlined, text, mark, danger }

class AppButton extends StatelessWidget {
  const AppButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.kind = ButtonKind.text,
    this.icon,
    this.trailingIcon,
    this.expand = false,
    this.semanticLabel,
    this.tooltip,
    this.maxLines = 2,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final ButtonKind kind;
  final IconData? icon;
  final IconData? trailingIcon;
  final bool expand;
  final String? semanticLabel;
  final String? tooltip;
  final int maxLines;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final enabled = onPressed != null;
    final filled = kind == ButtonKind.filled && enabled;
    final fg = !enabled
        ? c.ink3
        : switch (kind) {
            ButtonKind.filled => c.onAccent,
            ButtonKind.mark => c.mark,
            ButtonKind.danger => c.sevSevere,
            _ => c.accent,
          };
    final border = switch (kind) {
      ButtonKind.outlined => enabled ? c.accent : c.ruleStrong,
      ButtonKind.mark => enabled ? c.mark : c.ruleStrong,
      ButtonKind.danger => c.sevSevere,
      ButtonKind.filled when !enabled => c.ruleStrong,
      _ => null,
    };
    return Tappable(
      onTap: onPressed,
      label: semanticLabel,
      tooltip: tooltip,
      autofocus: autofocus,
      background: filled ? c.accent : null,
      alignment: Alignment.center,
      child: Container(
        width: expand ? double.infinity : null,
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: border == null
            ? null
            : BoxDecoration(
                border: Border.all(color: border),
                borderRadius: BorderRadius.circular(4),
              ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 20, color: fg),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                plainLabel(context, label),
                // At large text a button grows rather than cut its name.
                maxLines: context.layout.largeText ? null : maxLines,
                overflow: context.layout.largeText
                    ? null
                    : TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: context.text.button.copyWith(color: fg),
              ),
            ),
            if (trailingIcon != null) ...[
              const SizedBox(width: 4),
              Icon(trailingIcon, size: 20, color: fg),
            ],
          ],
        ),
      ),
    );
  }
}

class AppIconButton extends StatelessWidget {
  const AppIconButton(
    this.icon, {
    super.key,
    required this.label,
    required this.onPressed,
    this.shortcut,
    this.color,
    this.size = 48,
    this.selected,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final String? shortcut;
  final Color? color;
  final double size;
  final bool? selected;

  @override
  Widget build(BuildContext context) => Tappable(
    onTap: onPressed,
    label: label,
    selected: selected,
    tooltip: shortcut == null || !context.layout.keys
        ? label
        : '$label  $shortcut',
    minHeight: size,
    minWidth: size,
    alignment: Alignment.center,
    child: Icon(
      icon,
      color: onPressed == null
          ? context.colors.ruleStrong
          : color ?? context.colors.ink2,
    ),
  );
}

/// An inline link: accent text with a full-size target.
class LinkText extends StatelessWidget {
  const LinkText(this.label, {super.key, required this.onTap, this.external});

  final String label;
  final VoidCallback? onTap;
  final bool? external;

  @override
  Widget build(BuildContext context) => Tappable(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text.rich(
        TextSpan(
          text: plainLabel(context, label),
          children: [
            if (external ?? false)
              const WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.open_in_new, size: 16),
                ),
              ),
          ],
        ),
        style: context.text.label.copyWith(
          color: onTap == null ? context.colors.ink2 : context.colors.accent,
        ),
      ),
    ),
  );
}

class Disclosure extends StatelessWidget {
  const Disclosure({
    super.key,
    required this.title,
    required this.open,
    required this.onToggle,
    required this.child,
  });

  final String title;
  final bool open;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Tappable(
        onTap: onToggle,
        expandedState: open,
        child: Row(
          children: [
            Icon(
              open ? Icons.expand_more : Icons.chevron_right,
              size: 20,
              color: context.colors.ink2,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                title,
                style: context.text.label.copyWith(color: context.colors.ink2),
              ),
            ),
          ],
        ),
      ),
      if (open) child,
    ],
  );
}

/// A segmented control; wraps onto several lines when space runs out.
class Segmented<T> extends StatelessWidget {
  const Segmented({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final Map<T, String> options;
  final T? value;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final entry in options.entries)
          Tappable(
            onTap: onChanged == null ? null : () => onChanged!(entry.key),
            checked: entry.key == value,
            inGroup: true,
            alignment: Alignment.center,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 64),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: entry.key == value ? c.accentTint : null,
                border: Border.all(
                  color: entry.key == value ? c.accent : c.ruleStrong,
                  width: entry.key == value ? 2 : 1,
                ),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  entry.value,
                  style: weighted(
                    context.text.label,
                    entry.key == value ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The learner's own material: leading rule plus tint (UX §9.3).
class OwnBlock extends StatelessWidget {
  const OwnBlock({
    super.key,
    required this.child,
    this.color,
    this.tint,
    this.ruleWidth = 3,
  });

  final Widget child;
  final Color? color;
  final Color? tint;
  final double ruleWidth;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
    decoration: BoxDecoration(
      color: tint ?? context.colors.markTint,
      border: Border(
        left: BorderSide(color: color ?? context.colors.mark, width: ruleWidth),
      ),
    ),
    child: child,
  );
}

/// One authored line or paragraph with its inline markdown rendered.
class InlineText extends StatelessWidget {
  const InlineText(this.source, {super.key, required this.style});
  final String source;
  final TextStyle style;

  @override
  Widget build(BuildContext context) =>
      Text.rich(inlineSpan(context, source, style));
}

class Rule extends StatelessWidget {
  const Rule({super.key, this.space = 0});
  final double space;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: space),
    child: Container(height: 1, color: context.colors.rule),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.top = 32});
  final String title;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: top, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(plainLabel(context, title), style: context.text.heading),
    ),
  );
}

Future<bool> confirm(
  BuildContext context, {
  required String message,
  required String action,
  String cancel = 'Cancel',
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierColor: const Color(0x66000000),
    builder: (context) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(message, style: context.text.body),
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  AppButton(
                    action,
                    kind: ButtonKind.danger,
                    onPressed: () => Navigator.pop(context, true),
                  ),
                  AppButton(
                    cancel,
                    autofocus: true,
                    onPressed: () => Navigator.pop(context, false),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return result ?? false;
}
