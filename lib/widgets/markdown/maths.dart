/// Maths in the words the app draws (R33.1). The core finds the formulas and
/// says what they read as; each text is asked about once.
library;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../src/rust/api/studio.dart';
import '../../src/rust/api/types.dart';
import 'math_view.dart';
import 'parser.dart';

/// U+E000 + n in a parsed text stands for its formula n.
final mathMark = RegExp('[\uE000-\uF8FF]');

/// The formula [mark] stands for; null when it is a character of the text.
MathSpan? markedMath(String mark, List<MathSpan> math) {
  final n = mark.codeUnitAt(0) - 0xE000;
  return n < math.length ? math[n] : null;
}

/// [text] with each mark replaced by [say] of its formula.
String unmarkMaths(
  String text,
  List<MathSpan> math,
  String Function(MathSpan) say,
) => math.isEmpty
    ? text
    : text.replaceAllMapped(mathMark, (m) {
        final span = markedMath(m[0]!, math);
        return span == null ? m[0]! : say(span);
      });

/// [source] for the clipboard: each formula between `$` or `$$`.
String copyText(BuildContext context, String source) {
  final parsed = parseMaths(context, source);
  return unmarkMaths(parsed.text, parsed.spans, (f) => f.copy);
}

/// Without a dollar sign or a backslash there is nothing to ask about.
bool _mayHold(String text) => text.contains(r'$') || text.contains(r'\');

const _kept = 600;

class _Asked {
  final parsed = <String, MathText>{};
  final plain = <String, String>{};
  final speakable = <String, String>{};
}

final _asked = Expando<_Asked>();

T _once<T>(Map<String, T> cache, String key, T Function() ask) {
  // Last used goes to the end; the oldest leaves.
  final value = cache.remove(key) ?? ask();
  cache[key] = value;
  if (cache.length > _kept) cache.remove(cache.keys.first);
  return value;
}

Studio? _studio(BuildContext context) =>
    context.getInheritedWidgetOfExactType<AppScope>()?.notifier?.studio;

/// [source] with its formulas found, ready for the markdown parser.
MathText parseMaths(BuildContext context, String source) {
  final studio = _mayHold(source) ? _studio(context) : null;
  if (studio == null) return MathText(text: source, spans: const []);
  final cache = (_asked[studio] ??= _Asked()).parsed;
  return _once(cache, source, () => studio.mathParse(source: source));
}

/// A single-line label: each formula without its delimiters.
String plainMaths(Studio studio, String source) => _mayHold(source)
    ? _once(
        (_asked[studio] ??= _Asked()).plain,
        source,
        () => studio.mathPlain(source: source),
      )
    : source;

/// [plainMaths] where there is a [context].
String plainLabel(BuildContext context, String source) {
  final studio = _studio(context);
  return studio == null ? source : plainMaths(studio, source);
}

/// Markdown as one plain spoken line, for the name of a control that holds it.
String spokenLabel(BuildContext context, String source) {
  final studio = _studio(context);
  final said = studio == null || !_mayHold(source)
      ? source
      : _once(
          (_asked[studio] ??= _Asked()).speakable,
          source,
          () => studio.mathSpeakable(source: source),
        );
  return parseInline(said).map((s) => s.text).join();
}

/// What must stay on the line of the formula before it: closing punctuation,
/// and endings such as "-th".
final mathTail = RegExp(
  r"^(?:-\p{L}+|['’]s(?!\p{L}))?[.,;:!?…)\]}”’]*",
  unicode: true,
);

/// What must stay on the line of the formula after it: opening punctuation.
final mathHead = RegExp(r'[(\[{“‘«]+$');

/// A formula in a line of words. It says what it draws, so that a layout
/// measured ahead of time can make room for it.
class MathWidgetSpan extends WidgetSpan {
  MathWidgetSpan(
    this.math, {
    required TextStyle style,
    String head = '',
    String tail = '',
  }) : formula = (math.latex, style, tail, head),
       super(
         alignment: PlaceholderAlignment.baseline,
         baseline: TextBaseline.alphabetic,
         style: style,
         child: tail.isEmpty && head.isEmpty
             ? (MathView.span(
                 math.latex,
                 style: style,
                 spoken: math.spoken,
                 asTyped: math.source,
               ) as WidgetSpan).child
             // The paragraph scales the two by the text size itself.
             : Builder(
                 builder: (context) => MediaQuery.withNoTextScaling(
                   child: _tailed(
                     MathView(
                       math.latex,
                       style: style,
                       spoken: math.spoken,
                       asTyped: math.source,
                     ),
                     style,
                     tail,
                     head,
                   ),
                 ),
               ),
       );

  final MathSpan math;
  final MathFormula formula;
}

/// A formula and what may not wrap away from it, on one baseline.
Widget _tailed(Widget formula, TextStyle style, String tail, String head) =>
    tail.isEmpty && head.isEmpty
    ? formula
    : Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          if (head.isNotEmpty) Text(head, style: style),
          Flexible(child: formula),
          if (tail.isNotEmpty) Text(tail, style: style),
        ],
      );

typedef MathFormula = (String latex, TextStyle style, String tail, String head);

/// Draws [formulas] out of sight to learn how big they are, and hands the
/// sizes to [builder]: a text painter can't find out by itself.
class MathSizes extends StatefulWidget {
  const MathSizes({super.key, required this.formulas, required this.builder});

  final Set<MathFormula> formulas;
  final Widget Function(
    BuildContext context,
    PlaceholderDimensions Function(MathWidgetSpan span) sizeOf,
  )
  builder;

  @override
  State<MathSizes> createState() => _MathSizesState();
}

class _MathSizesState extends State<MathSizes> {
  final _sizes = <MathFormula, (Size, double)>{};

  PlaceholderDimensions _sizeOf(MathWidgetSpan span) {
    final em = MediaQuery.textScalerOf(context)
        .scale(span.formula.$2.fontSize ?? 16);
    final (size, baseline) =
        _sizes[span.formula] ?? (Size(em * 4, em * 1.5), em);
    return PlaceholderDimensions(
      size: size,
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      baselineOffset: baseline,
    );
  }

  void _measured(MathFormula formula, Size size, double baseline) {
    if (!mounted || _sizes[formula] == (size, baseline)) return;
    setState(() => _sizes[formula] = (size, baseline));
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.builder(context, _sizeOf);
    if (widget.formulas.isEmpty) return child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned(
          left: 0,
          top: 0,
          child: Offstage(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final formula in widget.formulas)
                  _Measured(
                    key: ValueKey(formula),
                    onSize: (size, baseline) =>
                        _measured(formula, size, baseline),
                    child: _tailed(
                      MathView(formula.$1, style: formula.$2),
                      formula.$2,
                      formula.$3,
                      formula.$4,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({super.key, required this.onSize, required super.child});

  final void Function(Size size, double baseline) onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasured(onSize);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderMeasured renderObject,
  ) => renderObject.onSize = onSize;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onSize);

  void Function(Size size, double baseline) onSize;

  @override
  void performLayout() {
    super.performLayout();
    final measured = size;
    final baseline =
        child!.getDistanceToBaseline(TextBaseline.alphabetic, onlyReal: true) ??
        measured.height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onSize(measured, baseline);
    });
  }
}
