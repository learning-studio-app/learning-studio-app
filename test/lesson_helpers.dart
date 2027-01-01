import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/lesson/ask_bar.dart';
import 'package:learning_studio/lesson/message_box.dart';
import 'package:learning_studio/study/review_stop.dart';
import 'package:learning_studio/study/step_view.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

extension LessonHarness on Harness {
  /// The page's own scroll position.
  ScrollPosition get page => tester
      .state<ScrollableState>(
        find
            .ancestor(
              of: find.byWidgetPredicate(
                (w) => w is StepContent || w is ReviewStopView,
              ),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  /// Reads to the end of the page, where the teacher's prompt appears.
  Future<void> toEnd() async {
    await settle();
    page.jumpTo(page.maxScrollExtent);
    await settle();
  }

  /// Taps one of the dock's quick replies.
  Future<void> quick(String label) async {
    await toEnd();
    await tap(label);
  }

  /// Types into the reply field and sends.
  Future<void> reply(String text) async {
    // A narrow window's box is in the panel, behind the Ask bar.
    if (find.byKey(replyFieldKey).evaluate().isEmpty) {
      await tester.tap(find.byKey(askBarKey));
      await settle();
    }
    await tester.tap(find.byKey(replyFieldKey));
    await settle();
    await tester.enterText(find.byKey(replyFieldKey), text);
    await settle();
    await tapLabel('Send');
  }
}
