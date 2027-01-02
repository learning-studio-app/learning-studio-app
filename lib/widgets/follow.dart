import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A thread view shorter than this, such as the phone's half sheet.
const shortThread = 420.0;

/// Where to scroll while following [reply]. That is the end, except in a short view,
/// where a reply that outgrows it is held at its start. It never scrolls back.
double followTo(ScrollPosition at, RenderObject? reply) {
  final end = at.maxScrollExtent;
  if (reply == null || !reply.attached || at.viewportDimension >= shortThread) {
    return end;
  }
  final top = RenderAbstractViewport.of(reply)
      .getOffsetToReveal(reply, 0)
      .offset;
  return math.min(end, math.max(at.pixels, top));
}
