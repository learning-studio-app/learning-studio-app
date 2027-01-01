import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/voice/commands.dart';

void main() {
  const table = {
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
    'second': VoiceCommand.second,
    'third': VoiceCommand.third,
    'fourth': VoiceCommand.fourth,
    'a': VoiceCommand.choiceA,
    'b': VoiceCommand.choiceB,
    'c': VoiceCommand.choiceC,
    'd': VoiceCommand.choiceD,
    'option b': VoiceCommand.choiceB,
    'answer b': VoiceCommand.choiceB,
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

  test('each phrase, however a recogniser writes it', () {
    for (final MapEntry(key: said, value: command) in table.entries) {
      expect(matchCommand(said), command, reason: said);
      final dressed = ' ${said[0].toUpperCase()}${said.substring(1)}. ';
      expect(matchCommand(dressed), command, reason: dressed);
    }
    expect(matchCommand('B.'), VoiceCommand.choiceB);
    expect(matchCommand('1st'), VoiceCommand.first);
    expect(matchCommand('Next, please.'), VoiceCommand.next);
    expect(matchCommand('Okay, next'), VoiceCommand.next);
    expect(matchCommand('the first'), VoiceCommand.first);
  });

  test('near misses are messages', () {
    for (final said in [
      'next one',
      'what comes next?',
      'be',
      'bee',
      'see',
      'sea',
      'dee',
      'check it',
      'can you check',
      'stop there and explain',
      'option e',
      'I had it',
      'pause the clip',
      'please',
      'banana',
      '',
    ]) {
      expect(matchCommand(said), isNull, reason: said);
    }
  });

  test('a letter spelt out is a choice only where asked for', () {
    expect(matchChoice('Be.'), VoiceCommand.choiceB);
    expect(matchChoice('bee'), VoiceCommand.choiceB);
    expect(matchChoice('sea'), VoiceCommand.choiceC);
    expect(matchChoice('option dee'), VoiceCommand.choiceD);
    expect(matchChoice('B'), VoiceCommand.choiceB);
    expect(matchChoice('2nd'), VoiceCommand.second);
    expect(matchChoice('2nd')!.place, 1);
    for (final said in ['check', 'next', 'banana', 'be quiet', 'I see']) {
      expect(matchChoice(said), isNull, reason: said);
    }
  });
}
