import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/papers/page_text.dart';

void main() {
  test('a word broken at a line end is one word again, and offsets hold', () {
    const raw = 'the same mar$softHyphen\r\nble lands\r\nagain.';
    final (:text, :offsets) = normalisePdfText(raw);
    expect(text, 'the same marble lands\nagain.');
    for (var i = 0; i < text.length; i++) {
      expect(raw[offsets[i]], text[i]);
    }
    expect(offsets.length, text.length + 1);
    expect(offsets.last, raw.length);
    expect(quoteText(raw), 'the same marble lands again.');
    expect(findPattern('Marble  lands').hasMatch(raw), isTrue);
    expect(findPattern('a.c').hasMatch('abc'), isFalse);
  });

  test('lines become paragraphs, and an empty page is a picture', () {
    final page = PageText.fromRaw(
      1,
      '1 Introduction\r\n'
      'A marble sorter weighs each marble and\r\n'
      'drops it into one of four trays.\r\n'
      'We measure how often two marbles of\r\n'
      'equal weight are separated by noise.',
    );
    expect(page.paragraphs.first, '1 Introduction');
    expect(page.paragraphs, hasLength(2));
    expect(page.isImage, isFalse);
    expect(PageText.fromRaw(2, ' 12 \r\n').isImage, isTrue);
  });
}
