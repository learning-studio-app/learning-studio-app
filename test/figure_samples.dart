import 'dart:math' as math;
import 'dart:typed_data';

import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/app/layout.dart';
import 'package:learning_studio/figures/scale.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'helpers.dart';
import 'math_text_test.dart' show MathStudio;

/// A plot as the core would send it: sampled, with its numbers.
PlotFigure plot({
  String title = 'Activations',
  String xLabel = 'x',
  String yLabel = 'output',
  Map<String, double Function(double)>? lines,
  List<PlotMark> marks = const [],
  double from = -3,
  double to = 3,
  double yMin = -1,
  double yMax = 3,
  List<double> yTicks = const [-1, 0, 1, 2, 3],
  int points = 200,
}) {
  lines ??= {'tanh': tanh};
  final series = [
    for (final MapEntry(:key, :value) in lines.entries)
      PlotSeries(
        label: key,
        points: [
          for (var i = 0; i < points; i++)
            () {
              final x = from + (to - from) * i / (points - 1);
              return PlotPoint(x: x, y: value(x));
            }(),
        ],
      ),
  ];
  return PlotFigure(
    title: title,
    xLabel: xLabel,
    yLabel: yLabel,
    xMin: from,
    xMax: to,
    yMin: yMin,
    yMax: yMax,
    xTicks: Float64List.fromList([-3, -1.5, 0, 1.5, 3]),
    yTicks: Float64List.fromList(yTicks),
    series: series,
    marks: marks,
    about: title,
    alt: 'How the activations squash their input.',
    summary:
        'Line chart, ${series.length} ${series.length == 1 ? 'line' : 'lines'}'
        ', x from −3 to 3',
    table: FigureTable(
      columns: ['x', ...lines.keys],
      rows: [
        for (var i = 0; i < 12; i++)
          () {
            final x = from + (to - from) * i / 11;
            return [
              formatValue(x),
              for (final f in lines!.values) formatValue(f(x)),
            ];
          }(),
      ],
    ),
  );
}

double tanh(double x) =>
    (math.exp(x) - math.exp(-x)) / (math.exp(x) + math.exp(-x));
double sigmoid(double x) => 1 / (1 + math.exp(-x));
double relu(double x) => math.max(0, x);
double leaky(double x) => math.max(.25 * x, x * .6);

final tanhPlot = plot(
  title: r'Activations, and where $\tanh$ saturates',
  lines: {r'$\tanh x$': tanh, r'$\sigma(x)$': sigmoid, 'ReLU': relu},
  marks: const [
    PlotMark(x: -2, y: -.964, label: 'flat'),
    PlotMark(x: 0, y: 0, label: r'slope $1$'),
  ],
);

DiagramFigure diagram(
  String title,
  DiagramLayout layout,
  List<(String, String, int, int)> nodes,
  List<(String, String, String?, bool)> edges,
) {
  final names = {for (final n in nodes) n.$1: n.$2};
  return DiagramFigure(
    title: title,
    layout: layout,
    nodes: [
      for (final (id, label, layer, order) in nodes)
        DiagramNode(id: id, label: label, layer: layer, order: order),
    ],
    edges: [
      for (final (from, to, label, back) in edges)
        DiagramEdge(from: from, to: to, label: label, back: back),
    ],
    alt: 'How a token becomes a prediction.',
    summary: '${nodes.length} parts',
    sentences: [for (final e in edges) '${names[e.$1]} goes to ${names[e.$2]}'],
  );
}

final pipeline = diagram(
  'One step of the model',
  DiagramLayout.flow,
  [
    ('t', 'Tokens', 0, 0),
    ('e', r'Embedding $x_t$', 1, 0),
    ('h', r'Hidden $h_t$', 2, 0),
    ('y', 'Logits', 3, 0),
  ],
  [
    ('t', 'e', null, false),
    ('e', 'h', r'$W_{xh}$', false),
    ('h', 'y', r'$W_{hy}$', false),
  ],
);

const _tenNames = [
  'Raw text',
  'Normalise',
  'Tokeniser',
  'Token ids',
  r'Embedding $E$',
  'Add positions',
  'Self-attention',
  'Feed-forward network',
  r'Logits $z$',
  r'$\mathrm{softmax}(z)$',
];

final longFlow = diagram(
  'From text to probabilities',
  DiagramLayout.flow,
  [for (var i = 0; i < 10; i++) ('$i', _tenNames[i], i, 0)],
  [
    for (var i = 0; i < 9; i++)
      ('$i', '${i + 1}', i == 6 ? 'attended' : null, false),
    ('5', '7', 'residual', false),
    ('9', '3', 'next token', true),
  ],
);

final tree = diagram(
  'A parse tree',
  DiagramLayout.tree,
  [
    ('s', 'Sentence', 0, 0),
    ('np', 'Noun phrase', 1, 0),
    ('vp', 'Verb phrase', 1, 1),
    ('d', 'Determiner', 2, 0),
    ('n', 'Noun', 2, 1),
    ('v', 'Verb', 2, 2),
  ],
  [
    ('s', 'np', null, false),
    ('s', 'vp', null, false),
    ('np', 'd', null, false),
    ('np', 'n', null, false),
    ('vp', 'v', null, false),
  ],
);

final stack = diagram(
  'Layers of a small network',
  DiagramLayout.layers,
  [
    ('a', r'$x_1$', 0, 0),
    ('b', r'$x_2$', 0, 1),
    ('c', r'$x_3$', 0, 2),
    ('h', r'$h_1$', 1, 0),
    ('i', r'$h_2$', 1, 1),
    ('o', r'$\hat{y}$', 2, 0),
  ],
  [
    ('a', 'h', null, false),
    ('b', 'h', null, false),
    ('b', 'i', null, false),
    ('c', 'i', null, false),
    ('h', 'o', null, false),
    ('i', 'o', null, false),
  ],
);

const shapes = GridFigure(
  title: 'Tensor shapes through one head',
  columns: ['Tensor', 'Shape', 'Holds', 'Made by', 'Used by'],
  rows: [
    [r'$X$', r'$n \times d$', 'inputs', 'embedding', r'$Q, K, V$'],
    [r'$Q$', r'$n \times d_k$', 'queries', r'$XW_Q$', 'scores'],
    [r'$QK^\top$', r'$n \times n$', 'scores', 'product', 'softmax'],
    [
      r'$\frac{QK^\top}{\sqrt{d_k}}$',
      r'$n \times n$',
      'scaled',
      'division',
      '',
    ],
  ],
  highlight: [GridCell(row: 2, col: 1), GridCell(row: 3, col: 1)],
  alt: 'The shape of each tensor in one attention head.',
  summary: 'Table, 4 rows, 5 columns',
);

/// A controller over a studio that finds maths, as the core does.
Future<AppController> mathController(WidgetTester tester) async {
  final h = await pumpApp(tester, studio: MathStudio());
  await tester.pumpWidget(const SizedBox());
  return h.app;
}

Widget figureApp({
  required AppController app,
  required Widget child,
  bool dark = false,
  double scale = 1,
  Size size = const Size(360, 780),
  bool reduceMotion = false,
}) => AppScope(
  controller: app,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildTheme(dark ? Brightness.dark : Brightness.light),
    builder: (context, app) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(scale),
        disableAnimations: reduceMotion,
      ),
      child: LayoutScope(
        info: LayoutInfo(
          size: size,
          pointer: false,
          keys: true,
          textScale: scale,
          reduceMotion: reduceMotion,
          readingStep: 2,
        ),
        child: app!,
      ),
    ),
    home: Scaffold(body: child),
  ),
);
