import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

class Node {
  Node(Map<Symbol, dynamic> a)
    : traversal = List.of(a[#childrenInTraversalOrder] as Int32List),
      hitTest = List.of(a[#childrenInHitTestOrder] as Int32List),
      transform = a[#transform] as Float64List,
      rect = a[#rect] as ui.Rect,
      label = a[#label] as String,
      traversalParent = a[#traversalParent] as int;
  final List<int> traversal, hitTest;
  final Float64List transform;
  final ui.Rect rect;
  final String label;
  final int traversalParent;
}

/// What the platform has been sent: the tree it would build from the updates.
final Map<int, Node> sent = {};
final List<String> updateFaults = [];

class EngineBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() => _Recorder();
}

class _Recorder implements ui.SemanticsUpdateBuilder {
  final _real = ui.SemanticsUpdateBuilder();

  @override
  void updateCustomAction({
    required int id,
    String? label,
    String? hint,
    int overrideId = -1,
  }) => _real.updateCustomAction(
    id: id,
    label: label,
    hint: hint,
    overrideId: overrideId,
  );

  @override
  ui.SemanticsUpdate build() {
    // An embedder forgets what can no longer be reached, so a later update
    // that brings a node back has to send it again.
    final problems = faults();
    if (problems.isNotEmpty) updateFaults.add(problems.take(4).join(' | '));
    final alive = <int>{0};
    final queue = [0];
    while (queue.isNotEmpty) {
      final node = sent[queue.removeLast()];
      for (final id in [...?node?.traversal, ...?node?.hitTest]) {
        if (alive.add(id)) queue.add(id);
      }
    }
    sent.removeWhere((id, _) => !alive.contains(id));
    return _real.build();
  }

  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName != #updateNode) return super.noSuchMethod(i);
    sent[i.namedArguments[#id] as int] = Node(i.namedArguments);
    return Function.apply(_real.updateNode, const [], i.namedArguments);
  }
}

/// Walks the tree as an embedder does and says what is wrong with it.
List<String> faults() {
  final found = <String>[];
  Set<int> walk(String order, List<int> Function(Node) children) {
    final seen = <int>{0};
    final queue = [0];
    while (queue.isNotEmpty) {
      final id = queue.removeLast();
      final node = sent[id];
      if (node == null) {
        found.add('$order: node $id is referenced but was never sent');
        continue;
      }
      if (node.transform.any((v) => !v.isFinite) || !node.rect.isFinite) {
        found.add('$order: node $id "${node.label}" has no finite geometry');
      }
      for (final child in children(node)) {
        if (!seen.add(child)) {
          found.add(
            '$order: node $child "${sent[child]?.label}" appears twice',
          );
          continue;
        }
        queue.add(child);
      }
    }
    return seen;
  }

  final traversal = walk('traversal', (n) => n.traversal);
  final hitTest = walk('hit test', (n) => n.hitTest);
  for (final id in hitTest.difference(traversal)) {
    found.add('node $id "${sent[id]?.label}" is hit testable but never read');
  }
  for (final id in traversal.difference(hitTest)) {
    found.add('node $id "${sent[id]?.label}" is read but not hit testable');
  }
  if (traversal.length < 6) found.add('only ${traversal.length} nodes');
  return found;
}
