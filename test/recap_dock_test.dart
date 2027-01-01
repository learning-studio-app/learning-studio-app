import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/lesson/dock_state.dart';
import 'package:learning_studio/src/rust/api/types.dart';

import 'helpers.dart';

OpenSteps open({int checks = 0, double min = 0, int labs = 0, int other = 0}) =>
    OpenSteps(
      checks: checks,
      checkMin: min,
      firstCheckSegmentId: checks == 0 ? null : 'L01.S05',
      labs: labs,
      otherSteps: other,
    );

void main() {
  test('R25.5: the closing prompt names what was skipped', () {
    final checks = recapSuggestionFor(open(checks: 4, min: 8, labs: 4));
    expect(
      checks.prompt,
      'That is the lesson. You skipped 4 checks; they take about 8 minutes '
      'and tell me what to bring back.',
    );
    expect(checks.checksSegmentId, 'L01.S05');
    final labs = recapSuggestionFor(open(labs: 4));
    expect(
      labs.prompt,
      'That is the lesson. 4 labs are still open; do them at a computer when '
      'you can.',
    );
    expect(labs.checksSegmentId, isNull);
  });

  testWidgets('R25.5: Do the checks opens the first skipped check', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: laptop);
    await h.study(27);
    expect(find.textContaining("You skipped"), findsOneWidget);
    await h.tap('Do the checks');
    final item = h.app.study!.item;
    expect(item, isA<TimelineItem_Step>());
    expect(h.app.study!.anchorStep.kind, StepKind.quiz);
  });
}
