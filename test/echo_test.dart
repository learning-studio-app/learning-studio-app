import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/voice/echo.dart';

void main() {
  const spoken = [
    'Forward mode needs one pass per input.',
    "Why doesn't reverse mode?",
  ];

  test("the teacher's own words are ignored", () {
    for (final heard in [
      'forward mode needs one pass',
      'why doesnt reverse mode',
      'Per input, why',
      '',
    ]) {
      expect(bargeIn(heard, spoken), isNull, reason: heard);
    }
  });

  test('two foreign words in a row interrupt, from the first of them', () {
    // "why" is being said, so what interrupts begins after it.
    expect(bargeIn('wait, why is that', spoken), 'is that');
    expect(
      bargeIn('wait, why is that', const ['The gradient flows back.']),
      'wait, why is that',
    );
    expect(
      bargeIn('forward mode hang on a second', spoken),
      'hang on a second',
    );
    expect(bargeIn('Hold on!', spoken), 'Hold on!');
  });

  test('one foreign word, or two apart, do not', () {
    expect(bargeIn('wait', spoken), isNull);
    expect(bargeIn('forward wait mode what pass', spoken), isNull);
  });

  test('with nothing spoken, two words are enough', () {
    expect(bargeIn('why', const []), isNull);
    expect(bargeIn('why though', const []), 'why though');
  });
}
