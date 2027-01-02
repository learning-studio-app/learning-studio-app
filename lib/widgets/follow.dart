import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../src/rust/api/types.dart';

/// A thread view shorter than this, such as the phone's half sheet.
const shortThread = 420.0;

/// A reply with a figure or a demo in it.
bool hasFigure(List<Card> cards) => cards.any(
  (c) =>
      c is Card_Figure ||
      c is Card_Plot ||
      c is Card_Diagram ||
      c is Card_Grid ||
      c is Card_Demo,
);

/// Where to scroll while following [reply]. That is the end, except that a reply
/// which outgrows the view is held at its start, so that the end of the thread
/// does not carry past it: one with a [figure], or any in a short view. It never
/// scrolls back.
double followTo(ScrollPosition at, RenderObject? reply, {bool figure = false}) {
  final end = at.maxScrollExtent;
  if (reply == null ||
      !reply.attached ||
      !figure && at.viewportDimension >= shortThread) {
    return end;
  }
  final top = RenderAbstractViewport.of(reply)
      .getOffsetToReveal(reply, 0)
      .offset;
  return math.min(end, math.max(at.pixels, top));
}
