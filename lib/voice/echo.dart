/// Telling the learner's words from the teacher's own, heard back through the
/// microphone (R27.9).
library;

List<String> _words(String text) => text
    .toLowerCase()
    .replaceAll(RegExp("['’]"), '')
    .split(RegExp(r'[^a-z0-9]+'))
    .where((w) => w.isNotEmpty)
    .toList();

/// The learner's words in [heard] once it interrupts what is being said, else
/// `null`.
///
/// [spokenLately] is the sentence being spoken and the one before it. Words
/// that occur in them are echo; two or more others in a row are a barge-in,
/// and everything from the first of them is the start of the utterance.
String? bargeIn(String heard, List<String> spokenLately) {
  final echo = {for (final sentence in spokenLately) ..._words(sentence)};
  final raw = heard.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  int? from;
  var foreign = 0;
  for (var i = 0; i < raw.length; i++) {
    final words = _words(raw[i]);
    if (words.isEmpty) continue;
    if (words.every(echo.contains)) {
      from = null;
      foreign = 0;
      continue;
    }
    from ??= i;
    if (++foreign == 2) return raw.sublist(from).join(' ');
  }
  return null;
}
