/// What the learner can say that is not a message (R27.4). A command is the
/// whole utterance, never part of one.
library;

enum VoiceCommand {
  next,
  notNow,
  notNeeded,
  repeat,
  readThePage,
  stop,
  pause,
  thatLostMe,
  noneOfThese,
  first,
  second,
  third,
  fourth,
  choiceA,
  choiceB,
  choiceC,
  choiceD,
  low,
  medium,
  high,
  check,
  commit,
  justShowMe,
  sayItAgain,
  hadIt,
  partly,
  missedIt;

  /// Which item of a list this picks, from 0, or `null`.
  int? get place => switch (this) {
    first || choiceA => 0,
    second || choiceB => 1,
    third || choiceC => 2,
    fourth || choiceD => 3,
    _ => null,
  };
}

const _phrases = <String, VoiceCommand>{
  'next': VoiceCommand.next,
  'continue': VoiceCommand.next,
  'not now': VoiceCommand.notNow,
  'not needed': VoiceCommand.notNeeded,
  'repeat': VoiceCommand.repeat,
  'read the page': VoiceCommand.readThePage,
  'stop': VoiceCommand.stop,
  'pause': VoiceCommand.pause,
  'that lost me': VoiceCommand.thatLostMe,
  'none of these': VoiceCommand.noneOfThese,
  'first': VoiceCommand.first,
  '1st': VoiceCommand.first,
  'second': VoiceCommand.second,
  '2nd': VoiceCommand.second,
  'third': VoiceCommand.third,
  '3rd': VoiceCommand.third,
  'fourth': VoiceCommand.fourth,
  '4th': VoiceCommand.fourth,
  'a': VoiceCommand.choiceA,
  'b': VoiceCommand.choiceB,
  'c': VoiceCommand.choiceC,
  'd': VoiceCommand.choiceD,
  'option a': VoiceCommand.choiceA,
  'option b': VoiceCommand.choiceB,
  'option c': VoiceCommand.choiceC,
  'option d': VoiceCommand.choiceD,
  'answer a': VoiceCommand.choiceA,
  'answer b': VoiceCommand.choiceB,
  'answer c': VoiceCommand.choiceC,
  'answer d': VoiceCommand.choiceD,
  'low': VoiceCommand.low,
  'medium': VoiceCommand.medium,
  'high': VoiceCommand.high,
  'check': VoiceCommand.check,
  'commit': VoiceCommand.commit,
  'just show me': VoiceCommand.justShowMe,
  'say it again': VoiceCommand.sayItAgain,
  'had it': VoiceCommand.hadIt,
  'partly': VoiceCommand.partly,
  'missed it': VoiceCommand.missedIt,
};

/// How a recogniser may spell a letter said alone.
const _heardLetters = <String, VoiceCommand>{
  'ay': VoiceCommand.choiceA,
  'eh': VoiceCommand.choiceA,
  'be': VoiceCommand.choiceB,
  'bee': VoiceCommand.choiceB,
  'see': VoiceCommand.choiceC,
  'sea': VoiceCommand.choiceC,
  'dee': VoiceCommand.choiceD,
};

const _fillers = {'please', 'okay', 'ok', 'the'};

/// The words of [utterance] without case, punctuation, or a leading or
/// trailing "please", "okay" or "the".
String _plain(String utterance) {
  final words = utterance
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim()
      .split(' ');
  while (words.length > 1 && _fillers.contains(words.first)) {
    words.removeAt(0);
  }
  while (words.length > 1 && _fillers.contains(words.last)) {
    words.removeLast();
  }
  return words.join(' ');
}

/// The command [utterance] is, or `null` when it is a message.
///
/// Letters and ordinals come back whether or not a question is open; the
/// lesson decides whether they apply.
VoiceCommand? matchCommand(String utterance) => _phrases[_plain(utterance)];

/// The choice [utterance] names, also by a recogniser's spelling of the letter
/// ("bee", "see"). Only for while a question is current, and it only selects:
/// `check` alone grades (R27.6).
VoiceCommand? matchChoice(String utterance) {
  var said = _plain(utterance);
  said = said.replaceFirst(RegExp(r'^(option|answer) (?=\S+$)'), '');
  final command = _heardLetters[said] ?? _phrases[said];
  return command?.place == null ? null : command;
}
