// Stand-ins for the core's built-in demos, in the shapes it sends.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:learning_studio/figures/scale.dart';
import 'package:learning_studio/src/rust/api/types.dart';

import 'math_text_test.dart' show MathStudio;

double _at(List<FormulaParam> values, String name, double or) =>
    values.where((v) => v.name == name).firstOrNull?.value ?? or;

DemoParam _param(
  String name,
  String label,
  double min,
  double max,
  double step,
  double value, [
  List<String> choices = const [],
]) => DemoParam(
  name: name,
  label: label,
  min: min,
  max: max,
  step: step,
  value: value,
  choices: choices,
);

const words = ['The', 'tired', 'cat', 'sat', 'down'];

DemoSetting attentionAt(List<FormulaParam> values) {
  final word = _at(values, 'word', 3).round();
  final t = _at(values, 'temperature', 1);
  const q = [0.0, 3.0, 0.0, 0.0, 0.0];
  final weights = [
    for (var r = 0; r < 5; r++)
      () {
        final raised = [
          for (var k = 0; k < 5; k++)
            math.exp(
              ((r == 2 && k == 1 ? 3 : q[(k + r) % 5]) + (k == r ? 1 : 0)) / t,
            ),
        ];
        final sum = raised.fold(0.0, (a, b) => a + b);
        return [for (final v in raised) v / sum];
      }(),
  ];
  final most = weights[word - 1].reduce(math.max);
  final low = weights.expand((r) => r).reduce(math.min);
  final high = weights.expand((r) => r).reduce(math.max);
  return DemoSetting(
    values: [
      FormulaParam(name: 'word', value: word.toDouble()),
      FormulaParam(name: 'temperature', value: t),
    ],
    words: [words[word - 1], formatValue(t)],
    sentence:
        'At temperature ${formatValue(t)}, “${words[word - 1]}” attends most '
        'to “${words[weights[word - 1].indexOf(most)]}”: '
        '${most.toStringAsFixed(2)}.',
    about:
        'Attention weights demo · word ${words[word - 1]}, '
        'temperature ${formatValue(t)}',
    view: DemoView.grid(
      figure: GridFigure(
        title: 'Attention weights',
        columns: const ['', ...words],
        rows: [
          for (var r = 0; r < 5; r++)
            [words[r], for (final w in weights[r]) w.toStringAsFixed(2)],
        ],
        highlight: [
          for (var c = 1; c <= 5; c++) GridCell(row: word - 1, col: c),
        ],
        alt: 'Each row is one word and how much it attends to each word.',
        summary: 'Table, 5 rows, 6 columns',
      ),
      shades: [
        for (final row in weights)
          Float64List.fromList([
            0,
            for (final w in row) (w - low) / (high - low),
          ]),
      ],
    ),
  );
}

DemoSetting descentAt(List<FormulaParam> values) {
  final rate = _at(values, 'learning_rate', .3);
  final start = _at(values, 'start', 3);
  final steps = _at(values, 'steps', 5).round();
  final path = [start];
  for (var i = 0; i < steps; i++) {
    path.add(path[i] - rate * 2 * path[i]);
  }
  final w = path.last;
  return DemoSetting(
    values: [
      FormulaParam(name: 'learning_rate', value: rate),
      FormulaParam(name: 'start', value: start),
      FormulaParam(name: 'steps', value: steps.toDouble()),
    ],
    words: [formatValue(rate), formatValue(start), '$steps'],
    sentence:
        'After $steps steps at learning rate ${formatValue(rate)}, w is '
        '${formatValue(w)} and the loss ${formatValue(w * w)}.',
    about:
        'Gradient descent demo · learning rate ${formatValue(rate)}, '
        'start ${formatValue(start)}, steps $steps',
    view: DemoView.plot(
      figure: PlotFigure(
        title: 'Gradient descent',
        xLabel: 'w',
        yLabel: 'loss',
        xMin: -5,
        xMax: 5,
        yMin: 0,
        yMax: 25,
        xTicks: Float64List.fromList([-5, -2.5, 0, 2.5, 5]),
        yTicks: Float64List.fromList([0, 10, 20]),
        series: [
          PlotSeries(
            label: 'loss = w²',
            points: [
              for (var i = 0; i <= 100; i++)
                PlotPoint(x: (i - 50) / 10, y: (i - 50) * (i - 50) / 100),
            ],
          ),
        ],
        marks: [
          for (final (i, at) in path.indexed)
            if (at.abs() <= 5)
              PlotMark(
                x: at,
                y: at * at,
                label: i == 0
                    ? 'start'
                    : i == steps
                    ? 'now'
                    : '',
              ),
        ],
        alt: 'Steps downhill on the curve loss = w squared.',
        summary: 'Line chart, 1 line, x from −5 to 5',
        table: FigureTable(
          columns: const ['step', 'w', 'loss'],
          rows: [
            for (final (i, at) in path.indexed)
              ['$i', formatValue(at), formatValue(at * at)],
          ],
        ),
      ),
    ),
  );
}

/// As the core's: a straight warm-up to the peak, then half a cosine to 0.
DemoSetting scheduleAt(List<FormulaParam> values) {
  final peak = _at(values, 'peak', .0003);
  final warmup = _at(values, 'warmup', 100);
  final step = _at(values, 'step', 500);
  double rate(double x) => x < warmup
      ? peak * x / warmup
      : peak * .5 * (1 + math.cos(math.pi * (x - warmup) / (1000 - warmup)));
  final now = rate(step);
  String words(double v) => v == 0 ? '0' : v.toStringAsPrecision(2);
  return DemoSetting(
    values: [
      FormulaParam(name: 'peak', value: peak),
      FormulaParam(name: 'warmup', value: warmup),
      FormulaParam(name: 'step', value: step),
    ],
    words: [words(peak), formatValue(warmup), formatValue(step)],
    sentence:
        'At step ${step.round()} the learning rate is ${words(now)}, '
        '${(now / peak * 100).round()}% of the peak, '
        '${step < warmup ? 'warming up' : 'falling'}.',
    about:
        'Learning-rate schedule demo · peak ${words(peak)}, warmup steps '
        '${warmup.round()}, at step ${step.round()}',
    view: DemoView.plot(
      figure: PlotFigure(
        title: 'Learning-rate schedule',
        xLabel: 'step',
        yLabel: 'learning rate',
        xMin: 0,
        xMax: 1000,
        yMin: 0,
        yMax: .001,
        xTicks: Float64List.fromList([0, 250, 500, 750, 1000]),
        yTicks: Float64List.fromList([0, .00025, .0005, .00075, .001]),
        series: [
          PlotSeries(
            label: 'learning rate',
            points: [
              for (var i = 0; i <= 200; i++)
                PlotPoint(x: i * 5.0, y: rate(i * 5.0)),
            ],
          ),
        ],
        marks: [PlotMark(x: step, y: now, label: 'now')],
        alt: 'The learning rate over 1000 steps of training.',
        summary: 'Line chart, 1 line, x from 0 to 1000',
        table: FigureTable(
          columns: const ['step', 'learning rate'],
          rows: [
            for (var i = 0; i <= 10; i++)
              ['${i * 100}', words(rate(i * 100.0))],
          ],
        ),
      ),
    ),
  );
}

class DemoStudio extends MathStudio {
  /// The values of each setting asked for.
  final sampled = <List<double>>[];

  /// `about` of each question asked.
  final asked = <String?>[];

  @override
  DemoSetting? sampleDemo({
    required String source,
    required List<FormulaParam> values,
  }) {
    sampled.add([for (final v in values) v.value]);
    if (source.contains('attention')) return attentionAt(values);
    if (source.contains('descent')) return descentAt(values);
    if (source.contains('schedule')) return scheduleAt(values);
    // Snapped, as the core does.
    return super.sampleDemo(
      source: source,
      values: [
        for (final v in values)
          FormulaParam(name: v.name, value: (v.value * 1e4).round() / 1e4),
      ],
    );
  }

  @override
  Future<AskResult> ask({required AskRequest request}) {
    asked.add(request.about);
    return super.ask(request: request);
  }
}

DemoFigure softmaxDemo(DemoStudio studio) => DemoFigure(
  source: '{"demo_id":"softmax_temperature"}',
  demoId: 'softmax_temperature',
  title: 'Softmax temperature',
  alt: 'Scores for the next word, turned into weights.',
  params: [_param('temperature', 'temperature', .1, 5, .1, 1)],
  setting: studio.sampleDemo(source: 'softmax_temperature', values: const [])!,
);

DemoFigure attentionDemo() => DemoFigure(
  source: '{"demo_id":"attention_weights"}',
  demoId: 'attention_weights',
  title: 'Attention weights',
  alt: 'How much each word attends to each of the others.',
  params: [
    _param('word', 'word', 1, 5, 1, 3, words),
    _param('temperature', 'temperature', .2, 3, .1, 1),
  ],
  setting: attentionAt(const []),
);

DemoFigure descentDemo() => DemoFigure(
  source: '{"demo_id":"gradient_descent"}',
  demoId: 'gradient_descent',
  title: 'Gradient descent',
  alt: 'Steps downhill on the curve loss = w squared.',
  params: [
    _param('learning_rate', 'learning rate', .05, 1.1, .05, .3),
    _param('start', 'start', -4, 4, .5, 3),
    _param('steps', 'steps', 0, 20, 1, 5),
  ],
  setting: descentAt(const []),
);

DemoFigure scheduleDemo() => DemoFigure(
  source: '{"demo_id":"learning_rate_schedule"}',
  demoId: 'learning_rate_schedule',
  title: 'Learning-rate schedule',
  alt: 'The learning rate over 1000 steps of training.',
  params: [
    _param('peak', 'peak', .0001, .001, .0001, .0003),
    _param('warmup', 'warmup steps', 0, 500, 50, 100),
    _param('step', 'at step', 0, 1000, 10, 500),
  ],
  setting: scheduleAt(const []),
);
