/// Rectangles on a picture, as fractions of it (the core's anchors).
library;

import 'dart:math' as math;

import '../src/rust/api/types.dart';

/// [r] of a picture as it lies once the picture is turned [turns] quarter
/// turns clockwise.
PageRect turned(PageRect r, int turns) => switch (turns % 4) {
  1 => PageRect(
    left: 1 - r.top - r.height,
    top: r.left,
    width: r.height,
    height: r.width,
  ),
  2 => PageRect(
    left: 1 - r.left - r.width,
    top: 1 - r.top - r.height,
    width: r.width,
    height: r.height,
  ),
  3 => PageRect(
    left: r.top,
    top: 1 - r.left - r.width,
    width: r.height,
    height: r.width,
  ),
  _ => r,
};

/// The other way: from the turned picture back to the stored one.
PageRect unturned(PageRect r, int turns) => turned(r, 4 - turns % 4);

const whole = PageRect(left: 0, top: 0, width: 1, height: 1);

/// The rectangle between two corners, held inside the picture and no smaller
/// than [minWidth] by [minHeight].
PageRect between(
  (double, double) a,
  (double, double) b, {
  double minWidth = 0,
  double minHeight = 0,
}) {
  double held(double v) => v.clamp(0.0, 1.0);
  (double, double) side(double from, double to, double least) {
    var low = math.min(held(from), held(to));
    final size = math.min(1.0, math.max((held(to) - held(from)).abs(), least));
    low = math.min(low, 1 - size);
    return (low, size);
  }

  final (x, width) = side(a.$1, b.$1, minWidth);
  final (y, height) = side(a.$2, b.$2, minHeight);
  return PageRect(left: x, top: y, width: width, height: height);
}

/// [r] moved and resized, still inside the picture.
PageRect nudged(
  PageRect r, {
  double dx = 0,
  double dy = 0,
  double dw = 0,
  double dh = 0,
  double minWidth = 0,
  double minHeight = 0,
}) {
  final width = (r.width + dw).clamp(math.min(minWidth, 1.0), 1.0).toDouble();
  final height = (r.height + dh)
      .clamp(math.min(minHeight, 1.0), 1.0)
      .toDouble();
  return PageRect(
    left: (r.left + dx).clamp(0.0, 1 - width).toDouble(),
    top: (r.top + dy).clamp(0.0, 1 - height).toDouble(),
    width: width,
    height: height,
  );
}

/// Indexes of [rects] in reading order: rows from the top, each left to right.
/// A mark's number is its place in this order, counted from 1.
List<int> readingOrder(List<PageRect> rects) {
  final order = List.generate(rects.length, (i) => i)
    ..sort((a, b) => rects[a].top.compareTo(rects[b].top));
  final out = <int>[];
  var at = 0;
  while (at < order.length) {
    // A row is what starts above the middle of its first mark.
    final first = rects[order[at]];
    final line = first.top + first.height / 2;
    var end = at + 1;
    while (end < order.length && rects[order[end]].top < line) {
      end++;
    }
    out.addAll(
      order.sublist(at, end)
        ..sort((a, b) => rects[a].left.compareTo(rects[b].left)),
    );
    at = end;
  }
  return out;
}

/// Where on the picture [r] is, for a screen reader.
String placeWords(PageRect r) {
  String third(double at, String low, String high) =>
      at < 1 / 3 ? low : (at > 2 / 3 ? high : '');
  final down = third(r.top + r.height / 2, 'upper', 'lower');
  final across = third(r.left + r.width / 2, 'left', 'right');
  if (down.isEmpty && across.isEmpty) return 'middle';
  return [down.isEmpty ? 'middle' : down, across].join(' ').trim();
}
