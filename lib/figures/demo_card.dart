/// A demo (R33.3, UX §7.13): a figure, up to three sliders and a sentence
/// about the setting. The core works out every setting on the device; nothing
/// of it is saved, and only **Ask about this** names it.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../theme/theme.dart';
import '../src/rust/api/types.dart'
    show
        DemoFigure,
        DemoParam,
        DemoSetting,
        DemoView_Bars,
        DemoView_Grid,
        DemoView_Plot,
        FormulaParam;
import '../widgets/controls.dart';
import '../widgets/markdown/maths.dart';
import '../widgets/track_slider.dart';
import 'figure_card.dart';

/// The built-in demo whose marks are steps along a way.
const _descent = 'gradient_descent';

class DemoCard extends StatefulWidget {
  const DemoCard(this.demo, {super.key, this.onAsk});

  final DemoFigure demo;

  /// Given what is to be asked about; null where there is no model.
  final void Function(String about)? onAsk;

  @override
  State<DemoCard> createState() => _DemoCardState();
}

class _DemoCardState extends State<DemoCard> {
  /// Where the thumbs are.
  late final _values = ValueNotifier(_start());

  /// What is drawn and said: it lags the thumbs under Reduce Motion.
  late final _setting = ValueNotifier(widget.demo.setting);
  late final _figure = ValueNotifier(_figureOf(widget.demo.setting));

  List<double> _start() => [
    for (final v in widget.demo.setting.values) v.value,
  ];

  static Object _figureOf(DemoSetting setting) => switch (setting.view) {
    DemoView_Plot(:final figure) => figure,
    DemoView_Bars(:final figure) => figure,
    DemoView_Grid(:final figure, :final shades) => ShadedGrid(figure, shades),
  };

  @override
  void initState() {
    super.initState();
    _setting.addListener(() => _figure.value = _figureOf(_setting.value));
  }

  @override
  void didUpdateWidget(DemoCard old) {
    super.didUpdateWidget(old);
    // The same demo read again keeps where the sliders were put.
    if (old.demo.source == widget.demo.source) return;
    _values.value = _start();
    _setting.value = widget.demo.setting;
  }

  @override
  void dispose() {
    _values.dispose();
    _setting.dispose();
    _figure.dispose();
    super.dispose();
  }

  void _sample() {
    final at = _values.value;
    final now = _setting.value.values;
    if (listEquals(at, [for (final v in now) v.value])) return;
    final made = AppScope.of(context).studio.sampleDemo(
      source: widget.demo.source,
      values: [
        for (final (i, p) in widget.demo.params.indexed)
          FormulaParam(name: p.name, value: at[i]),
      ],
    );
    if (made != null) _setting.value = made;
  }

  void _move(int i, double value) {
    _values.value = [..._values.value]..[i] = value;
    if (!context.layout.reduceMotion) _sample();
  }

  void _reset() {
    _values.value = _start();
    _sample();
  }

  @override
  Widget build(BuildContext context) {
    final demo = widget.demo;
    final ask = widget.onAsk;
    return FigureCard(
      _figure.value,
      live: _figure,
      name: 'Demo',
      title: demo.title,
      path: demo.demoId == _descent,
      caption: _Sentence(_setting),
      onAsk: ask == null ? null : () => ask(_setting.value.about),
      below: [
        ValueListenableBuilder(
          valueListenable: _values,
          builder: (context, values, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, p) in demo.params.indexed)
                _Param(
                  param: p,
                  value: values[i],
                  onChanged: (v) => _move(i, v),
                  onChangeEnd: _sample,
                ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: AppButton('Reset', onPressed: _reset),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A slider's value as it is written: as many places as its step has.
String paramWords(DemoParam p, double value) {
  if (p.choices.isNotEmpty) {
    final at = (value - p.min).round().clamp(0, p.choices.length - 1);
    return p.choices[at];
  }
  var places = 0;
  while (places < 8 &&
      ((p.step - double.parse(p.step.toStringAsFixed(places))).abs() >
          p.step * 1e-6)) {
    places++;
  }
  var text = value.toStringAsFixed(places);
  if (text.contains('.')) text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  if (text == '-0') return '0';
  return text.replaceAll('-', '−');
}

class _Param extends StatelessWidget {
  const _Param({
    required this.param,
    required this.value,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final DemoParam param;
  final double value;
  final ValueChanged<double> onChanged;
  final VoidCallback onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final name = plainLabel(context, param.label);
    final small = context.text.small;
    final ends = small.copyWith(color: context.colors.ink2, fontSize: 12);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The slider says both to a screen reader.
        ExcludeSemantics(
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            children: [
              InlineText(
                param.label,
                style: small.copyWith(color: context.colors.ink2),
              ),
              Text(
                paramWords(param, value),
                style: weighted(
                  small,
                  FontWeight.w600,
                ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
          ),
        ),
        // The ends flank the track, so that a slider takes one row less.
        Row(
          children: [
            ExcludeSemantics(
              child: Text(paramWords(param, param.min), style: ends),
            ),
            Expanded(
              child: TrackSlider(
                label: name,
                value: value,
                min: param.min,
                max: param.max,
                divisions: ((param.max - param.min) / param.step).round(),
                ticks: false,
                format: (v) => paramWords(param, v),
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
            ExcludeSemantics(
              child: Text(paramWords(param, param.max), style: ends),
            ),
          ],
        ),
        const SizedBox(height: 4),
      ],
    );
  }
}

/// The sentence about the setting. It changes on screen at once, and is
/// announced at most once a second.
class _Sentence extends StatefulWidget {
  const _Sentence(this.setting);
  final ValueListenable<DemoSetting> setting;

  @override
  State<_Sentence> createState() => _SentenceState();
}

class _SentenceState extends State<_Sentence> {
  static const _apart = Duration(seconds: 1);

  late String _said = widget.setting.value.sentence;
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    widget.setting.addListener(_changed);
  }

  void _changed() {
    if (_wait != null) {
      // The words on screen change now; what is said waits its turn.
      setState(() {});
      return;
    }
    setState(() => _said = widget.setting.value.sentence);
    _wait = Timer(_apart, _waited);
  }

  void _waited() {
    _wait = null;
    if (mounted && _said != widget.setting.value.sentence) _changed();
  }

  @override
  void dispose() {
    _wait?.cancel();
    widget.setting.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Semantics(
      container: true,
      liveRegion: true,
      label: plainLabel(context, _said),
      excludeSemantics: true,
      child: Text(
        plainLabel(context, widget.setting.value.sentence),
        style: context.text.bodySmall,
      ),
    ),
  );
}
