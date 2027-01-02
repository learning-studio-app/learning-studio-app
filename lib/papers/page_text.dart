/// A page's text as PDFium extracts it, tidied for reading, quoting and matching.
library;

/// PDFium writes a hyphen that only breaks a word at a line end as this.
const softHyphen = '\u0002';

/// [text] with the line breaks of hyphenated words taken out and other line breaks kept
/// as `\n`. `offsets[i]` is where `text[i]` came from in the raw text, and
/// `offsets[text.length]` is the raw length.
({String text, List<int> offsets}) normalisePdfText(String raw) {
  final out = StringBuffer();
  final offsets = <int>[];
  var i = 0;
  while (i < raw.length) {
    final c = raw[i];
    if (c == softHyphen) {
      i++;
      while (i < raw.length && (raw[i] == '\r' || raw[i] == '\n')) {
        i++;
      }
      continue;
    }
    if (c != '\r') {
      out.write(c);
      offsets.add(i);
    }
    i++;
  }
  offsets.add(raw.length);
  return (text: out.toString(), offsets: offsets);
}

/// A passage as one line, for a quote.
String quoteText(String raw) =>
    normalisePdfText(raw).text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// What to search a page's raw text for: any case, any run of space, and words that
/// break across lines.
RegExp findPattern(String query) {
  final words = query.trim().split(RegExp(r'\s+'));
  final broken = '(?:$softHyphen[\\r\\n]*)?';
  return RegExp(
    words
        .map((w) => w.runes.map((r) => RegExp.escape(String.fromCharCode(r))))
        .map((letters) => letters.join(broken))
        .join(r'\s+'),
    caseSensitive: false,
    unicode: false,
  );
}

/// One page for the Text view.
class PageText {
  PageText(this.page, this.text, this.paragraphs, this.isImage);

  factory PageText.fromRaw(int page, String raw) {
    final text = normalisePdfText(raw).text.trim();
    return PageText(
      page,
      text,
      _paragraphs(text),
      text.replaceAll(RegExp(r'\s'), '').length < 20,
    );
  }

  final int page;
  final String text;
  final List<String> paragraphs;

  /// Fewer than 20 characters: a picture of a page.
  final bool isImage;
}

/// A PDF has lines, not paragraphs. One ends at a blank line, at a sentence that stops
/// well short of the full line, or after a heading.
List<String> _paragraphs(String text) {
  final lines = [for (final line in text.split('\n')) line.trim()];
  final full = lines.fold(0, (m, l) => l.length > m ? l.length : m);
  final out = <String>[];
  final current = <String>[];
  void end() {
    if (current.isNotEmpty) out.add(current.join(' '));
    current.clear();
  }

  final stops = RegExp(r'[.!?:]["”’)\]]?$');
  final opens = RegExp(r'^[A-Z0-9]');
  var headed = true; // the page's start reads like the end of a heading
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.isEmpty) {
      end();
      headed = true;
      continue;
    }
    // A heading: a short line with no full stop, after a finished paragraph or
    // another heading, with a new sentence or heading under it.
    final heading =
        line.length < full * 0.6 &&
        !stops.hasMatch(line) &&
        !line.endsWith(',') &&
        !line.endsWith('-') &&
        opens.hasMatch(line) &&
        (headed || (i > 0 && stops.hasMatch(lines[i - 1]))) &&
        i + 1 < lines.length &&
        opens.hasMatch(lines[i + 1]);
    if (heading) end();
    current.add(line);
    headed = heading;
    if (heading || (line.length < full * 0.8 && stops.hasMatch(line))) end();
  }
  end();
  return out;
}
