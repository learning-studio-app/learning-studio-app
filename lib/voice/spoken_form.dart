/// Teacher text as it is said aloud (R27.8, UX §6.6.6). The screen text is
/// never changed.
library;

const _codeOnScreen = 'See the code on screen.';
const _formula = 'the formula on screen';

/// [textMd], markdown-lite, as the sentences to speak in order.
List<String> spokenForm(String textMd) {
  final sentences = <String>[];
  void say(String block) => sentences.addAll(_sentences(_inline(block)));

  final lines = textMd.replaceAll('\r\n', '\n').split('\n');
  var code = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.startsWith('```') || line.startsWith(r'$$')) {
      final fence = line.startsWith('```') ? '```' : r'$$';
      if (!(line.length > fence.length && line.endsWith(fence))) {
        while (++i < lines.length && !lines[i].trim().endsWith(fence)) {}
      }
      if (fence == r'$$') {
        sentences.add('The formula is on screen.');
      } else if (!code) {
        sentences.add(_codeOnScreen);
        code = true;
      }
      continue;
    }
    if (line.isEmpty) continue;
    code = false;
    if (line.startsWith('|')) {
      final rows = [line];
      while (i + 1 < lines.length && lines[i + 1].trim().startsWith('|')) {
        rows.add(lines[++i].trim());
      }
      sentences.add(_table(rows));
      continue;
    }
    say(
      line.replaceFirst(RegExp(r'^(#{1,6}\s+|>\s*|[-*+•]\s+|\d+[.)]\s+)'), ''),
    );
  }
  return sentences;
}

String _table(List<String> rows) {
  final header = rows.first
      .split('|')
      .map((cell) => _inline(cell.trim()).trim())
      .where((cell) => cell.isNotEmpty)
      .join(', ');
  final rule = RegExp(r'^\|[\s:|-]+$');
  final count = rows.skip(1).where((row) => !rule.hasMatch(row)).length;
  return 'There is a table on screen: $header, '
      '$count ${count == 1 ? 'row' : 'rows'}.';
}

// ------------------------------------------------------------------- inline

final _held = RegExp('\u0001(\\d+)\u0002');

String _inline(String text) {
  final kept = <String>[];
  String keep(String spoken) {
    kept.add(spoken);
    return '\u0001${kept.length - 1}\u0002';
  }

  var s = text
      .replaceAllMapped(RegExp(r'`([^`]*)`'), (m) => keep(_code(m[1]!)))
      // Not a price: no space inside the dollars, no digit after.
      .replaceAllMapped(
        RegExp(r'\$(?![\s$])([^$]*?[^\s$\\])\$(?!\d)'),
        (m) => keep(_tex(m[1]!)),
      )
      .replaceAllMapped(
        RegExp(r'!?\[([^\]]*)\]\((?:[^()]|\([^()]*\))*\)'),
        (m) => m[1]!,
      )
      .replaceAll(
        RegExp(r'<?\b(https?://|www\.)\S*?(?=>?[.,;:!?)\]]*(\s|$))>?'),
        'a link on screen',
      )
      .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m[1]!)
      .replaceAllMapped(
        RegExp(r'(?<![\w*])\*(?!\s)([^*]+?)(?<!\s)\*(?![\w*])'),
        (m) => m[1]!,
      );
  s = _ids(s);
  s = _units(s);
  // A spaced dot before a word separates items; it does not multiply.
  s = _math(s.replaceAll(RegExp(r' · (?=[A-Za-z]{3})'), ', '));
  s = s
      .replaceAll(RegExp(r'~\s*(?=\d)'), 'about ')
      .replaceAll('§', 'section ')
      .replaceAll('&', 'and')
      .replaceAll(RegExp(r'(?<=\w)_(?=\w)'), ' ');
  s = s.replaceAllMapped(_held, (m) => kept[int.parse(m[1]!)]);
  return s
      .replaceAll(RegExp(r'\(\s*[,;]?\s*\)'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAllMapped(RegExp(r' ([.,;:!?)])'), (m) => m[1]!)
      .trim();
}

String _ids(String s) => s
    .replaceAll(RegExp(r'\(?\bfrom the course\b\)?', caseSensitive: false), '')
    // Token counts under a model's reply.
    .replaceAll(
      RegExp(r'\b[\d,.]+k? in · [\d,.]+k? out( tokens)?|\btokens unknown\b'),
      '',
    )
    .replaceAll(
      RegExp(
        r'\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b',
      ),
      '',
    )
    .replaceAll(RegExp(r'\bL\d\d\.Q\d+\b|\bP-[a-z]+(-[a-z]+)+\b'), '')
    .replaceAll(
      RegExp(
        r'\b(autodiff|dist|frontier|inf|jax|math|post|sys|tfm|train)'
        r'\.[a-z0-9]+(_[a-z0-9]+)+\b(?!\()',
      ),
      '',
    )
    .replaceAllMapped(
      RegExp(r'\bL(\d\d)\.EX(\d+)\b'),
      (m) => 'lesson ${int.parse(m[1]!)} exercise ${m[2]}',
    )
    .replaceAllMapped(
      RegExp(r'\bL\d\d\.S(\d\d)\b'),
      (m) => 'step ${int.parse(m[1]!)}',
    )
    .replaceAllMapped(
      RegExp(r'\bL(\d\d)\b'),
      (m) => 'lesson ${int.parse(m[1]!)}',
    );

const _prefixes = {
  'K': 'kilo',
  'M': 'mega',
  'G': 'giga',
  'T': 'tera',
  'P': 'peta',
};

const _counts = {'K': 'thousand', 'M': 'million', 'B': 'billion'};

String _units(String s) => s
    .replaceAllMapped(
      RegExp(r'(\b\d[\d,]*(?:\.\d+)? ?)?\b([KMGTP])(i?)B(/s)?(?![\w/])'),
      (m) {
        final number = m[1]?.trim();
        final prefix = m[3]!.isEmpty
            ? _prefixes[m[2]]!
            : '${_prefixes[m[2]]!.substring(0, 2)}bi';
        final unit = '${prefix}byte${number == '1' ? '' : 's'}';
        return '${number == null ? '' : '$number '}$unit'
            '${m[4] == null ? '' : ' per second'}';
      },
    )
    .replaceAllMapped(
      RegExp(r'\b([KMGTP])?FLOP/s\b'),
      (m) => '${_prefixes[m[1]] ?? ''}flops per second',
    )
    .replaceAllMapped(
      RegExp(r'\b(\d[\d,]*(?:\.\d+)?)([KMB])\b'),
      (m) => '${m[1]} ${_counts[m[2]]}',
    );

// --------------------------------------------------------------------- math

const _superscripts = {
  '⁰': '0',
  '¹': '1',
  '²': '2',
  '³': '3',
  '⁴': '4',
  '⁵': '5',
  '⁶': '6',
  '⁷': '7',
  '⁸': '8',
  '⁹': '9',
  'ⁿ': 'n',
  'ᵐ': 'm',
  'ᵏ': 'k',
  'ˣ': 'x',
  'ᵀ': 'T',
  '⁻': '-',
};

const _subscripts = {
  '₀': '0',
  '₁': '1',
  '₂': '2',
  '₃': '3',
  '₄': '4',
  '₅': '5',
  '₆': '6',
  '₇': '7',
  '₈': '8',
  '₉': '9',
  'ᵢ': 'i',
  'ⱼ': 'j',
  'ₖ': 'k',
  'ₗ': 'l',
  'ₘ': 'm',
  'ₙ': 'n',
  'ₕ': 'h',
  'ₜ': 't',
  'ₓ': 'x',
};

const _greek = {
  'α': 'alpha',
  'β': 'beta',
  'γ': 'gamma',
  'δ': 'delta',
  'Δ': 'delta',
  'ε': 'epsilon',
  'η': 'eta',
  'θ': 'theta',
  'Θ': 'theta',
  'λ': 'lambda',
  'μ': 'mu',
  'µ': 'mu',
  'π': 'pi',
  'ρ': 'rho',
  'σ': 'sigma',
  'φ': 'phi',
  'Φ': 'phi',
  'Ψ': 'psi',
};

const _words = [
  'zero',
  'one',
  'two',
  'three',
  'four',
  'five',
  'six',
  'seven',
  'eight',
  'nine',
  'ten',
  'eleven',
  'twelve',
];

/// Characters that make a word part of a formula.
final _mathChar = RegExp(
  '[·×≈≤≥≠∂ℝ√∑Σ∫∇∈‖∏Π∝≪≫⊙∘±←⇒↔≻ℓ÷−=^'
  '\u0302${_superscripts.keys.join()}${_subscripts.keys.join()}'
  '${_greek.keys.join()}]',
);

/// Alone between spaces, these join their neighbours into one formula.
const _joiners = {
  '=',
  '+',
  '−',
  '-',
  '≈',
  '≤',
  '≥',
  '≠',
  '·',
  '×',
  '÷',
  '<',
  '>',
  '∝',
  '≪',
  '≫',
  '∈',
};

String _math(String s) {
  s = s.replaceAllMapped(RegExp(r'\bO\(((?:[^()]|\([^()]*\))*)\)'), (m) {
    final inner = _say(m[1]!);
    return inner == null ? _formula : 'order $inner';
  });
  final words = s.split(RegExp(r'\s+'));
  final mathy = [for (final w in words) _mathChar.hasMatch(w)];
  for (var i = 1; i < words.length - 1; i++) {
    // A hyphen between words is a dash, not a minus.
    final dash =
        words[i] == '-' && !RegExp(r'^\(?(\d|\w\b)').hasMatch(words[i + 1]);
    if (_joiners.contains(words[i]) && !dash) {
      mathy[i - 1] = mathy[i] = mathy[i + 1] = true;
    }
  }
  final out = <String>[];
  for (var i = 0; i < words.length; i++) {
    if (!mathy[i]) {
      out.add(words[i].replaceAll('→', 'to'));
      continue;
    }
    var end = i;
    while (end + 1 < words.length && mathy[end + 1]) {
      end++;
    }
    var run = words.sublist(i, end + 1).join(' ');
    // Sentence punctuation is not part of the formula.
    final tail = RegExp(r'[.,;:!?]+$').firstMatch(run)?[0] ?? '';
    run = run.substring(0, run.length - tail.length);
    out.add('${_say(run) ?? _formula}$tail');
    i = end;
  }
  return out.join(' ');
}

/// [formula] in words, or `null` when it is too long or has a symbol with no
/// spoken name.
String? _say(String formula) {
  final symbols = RegExp(r'[A-Za-z]+|\d+(?:[.,]\d+)*|[^\s(),\[\]\x01\x02]')
      .allMatches(formula)
      .length;
  if (symbols > 12) return null;
  var s = formula
      .replaceAllMapped(
        RegExp(r'∂([^\s/]+)/∂([^\s/),;]+)'),
        (m) => 'd ${m[1]} by d ${m[2]}',
      )
      .replaceAllMapped(
        RegExp('ℝ([${_superscripts.keys.join()}]+)'),
        (m) =>
            'R ${[for (final c in m[1]!.split('')) c == 'ˣ' ? 'by' : _superscripts[c]!].join(' ')}',
      )
      .replaceAllMapped(RegExp(r'\^\{?(-?\w+)\}?'), (m) => ' ${_power(m[1]!)}')
      .replaceAllMapped(RegExp('\\b10([${_superscripts.keys.join()}]+)'), (m) {
        final n = [for (final c in m[1]!.split('')) _superscripts[c]!].join();
        final value = int.tryParse(n);
        final word = value != null && value >= 0 && value < _words.length
            ? _words[value]
            : n.replaceFirst('-', 'minus ');
        return 'ten to the $word';
      })
      .replaceAllMapped(
        RegExp('[${_superscripts.keys.join()}]+'),
        (m) =>
            ' ${_power([for (final c in m[0]!.split('')) _superscripts[c]!].join())} ',
      )
      .replaceAllMapped(
        RegExp('[${_subscripts.keys.join()}]'),
        (m) => ' ${_subscripts[m[0]]} ',
      )
      // "8×" with nothing after it is "8 times".
      .replaceAll(RegExp(r'(?<=\d)×(?![\w(])'), ' times ')
      .replaceAll('·', ' times ')
      .replaceAll('×', ' by ')
      .replaceAll('≈', ' is about ')
      .replaceAll('≤', ' at most ')
      .replaceAll('≥', ' at least ')
      .replaceAll('≠', ' is not ')
      .replaceAll('→', ' to ')
      .replaceAll('=', ' equals ')
      .replaceAll('+', ' plus ')
      .replaceAll('−', ' minus ')
      .replaceAll(' - ', ' minus ')
      .replaceAll('÷', ' divided by ')
      .replaceAll('<', ' less than ')
      .replaceAll('>', ' greater than ')
      .replaceAll('∂', ' d ')
      .replaceAll(RegExp(r'(?<=[A-Za-z]{2})/(?=[A-Za-z]{2})'), ' per ')
      .replaceAll('/', ' over ')
      .replaceAll('_', ' ')
      .replaceAll('ℝ', ' R ')
      .replaceAll('ℓ', ' l ');
  s = s.replaceAllMapped(
    RegExp('[${_greek.keys.join()}]'),
    (m) => ' ${_greek[m[0]]} ',
  );
  if (RegExp('[^\x00-\x7f–—’‘“”…\u0001\u0002]').hasMatch(s) ||
      RegExp(r'[\\^|{}]').hasMatch(s)) {
    return null;
  }
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _power(String n) => switch (n) {
  '2' => 'squared',
  '3' => 'cubed',
  'T' => 'transpose',
  _ => 'to the ${n.replaceFirst('-', 'minus ')}',
};

// ------------------------------------------------------------ code and TeX

String _code(String code) {
  code = code.trim();
  // "=" and "^" are ordinary code; the other signs make it a formula.
  if (_mathChar.allMatches(code).any((m) => m[0]!.codeUnitAt(0) > 127)) {
    return _say(code.replaceAll('_', ' ')) ?? _formula;
  }
  if (code.length > 24) return 'the code on screen';
  var s = code;
  final call = RegExp(r'(?<=[\w\]])\(([^()]*)\)');
  while (call.hasMatch(s)) {
    s = s.replaceFirstMapped(
      call,
      (m) => m[1]!.trim().isEmpty ? '' : ' of ${m[1]}',
    );
  }
  return s
      .replaceAll(RegExp(r'(?<=\w)\.(?=\w)'), ' dot ')
      .replaceAll(RegExp(r'[^A-Za-z0-9 ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

const _texNames = {
  'cdot': 'times',
  'times': 'by',
  'approx': 'is about',
  'le': 'at most',
  'leq': 'at most',
  'ge': 'at least',
  'geq': 'at least',
  'ne': 'is not',
  'neq': 'is not',
  'to': 'to',
  'rightarrow': 'to',
  'partial': 'd',
  'top': 'transpose',
  'alpha': 'alpha',
  'beta': 'beta',
  'gamma': 'gamma',
  'delta': 'delta',
  'epsilon': 'epsilon',
  'eta': 'eta',
  'theta': 'theta',
  'lambda': 'lambda',
  'mu': 'mu',
  'pi': 'pi',
  'rho': 'rho',
  'sigma': 'sigma',
  'phi': 'phi',
};

String _tex(String tex) {
  final tokens = RegExp(r'\\[A-Za-z]+|\d+(?:\.\d+)?|[A-Za-z]|\S')
      .allMatches(tex)
      .map((m) => m[0]!)
      .toList();
  final symbols = tokens.where((t) => !'{}()^_'.contains(t)).length;
  if (symbols > 12) return _formula;
  var at = 0;

  /// One group or one token, or `null` for something with no spoken name.
  late String? Function() atom;
  String? sequence(bool Function(String) stop) {
    final words = <String>[];
    while (at < tokens.length && !stop(tokens[at])) {
      final word = atom();
      if (word == null) return null;
      words.add(word);
    }
    return words.join(' ');
  }

  atom = () {
    if (at >= tokens.length) return null;
    final t = tokens[at++];
    if (t == '{') {
      final inner = sequence((t) => t == '}');
      if (at++ >= tokens.length) return null;
      return inner;
    }
    if (t == '^') {
      final power = atom();
      return power == null ? null : _power(power == 'transpose' ? 'T' : power);
    }
    if (t == '_') return atom();
    if (t == r'\frac') {
      final over = atom(), under = atom();
      return over == null || under == null ? null : '$over over $under';
    }
    if (t == r'\sum') {
      var index = '';
      if (at < tokens.length && tokens[at] == '_') {
        at++;
        final under = atom();
        if (under == null) return null;
        index = ' over $under';
      }
      final rest = sequence((t) => t == '}');
      return rest == null ? null : 'the sum$index of $rest';
    }
    if (t == r'\mathbb') return atom();
    if (t.startsWith('\\')) return _texNames[t.substring(1)];
    return switch (t) {
      '=' => 'equals',
      '+' => 'plus',
      '-' => 'minus',
      '/' => 'over',
      '(' || ')' || ',' => '',
      _ => RegExp(r'^[A-Za-z0-9]').hasMatch(t) ? t : null,
    };
  };

  final spoken = sequence((_) => false);
  return spoken == null
      ? _formula
      : spoken.replaceAll(RegExp(r'\s+'), ' ').trim();
}

// ---------------------------------------------------------------- sentences

const _abbreviations = {
  'e.g',
  'i.e',
  'vs',
  'cf',
  'al',
  'approx',
  'fig',
  'eq',
  'sec',
  'dr',
  'mr',
  'ms',
  'st',
};

Iterable<String> _sentences(String block) sync* {
  var start = 0;
  for (final end in RegExp(r'[.?!:]+["”’)\]]*(?= )').allMatches(block)) {
    if (block[end.start] == '.') {
      final before = RegExp(r'[A-Za-z.]+$')
          .firstMatch(block.substring(start, end.start))?[0]
          ?.toLowerCase();
      if (_abbreviations.contains(before)) continue;
      // "etc." ends a sentence only before a capital.
      if (before == 'etc' &&
          RegExp(r'^ [a-z(]').hasMatch(block.substring(end.end))) {
        continue;
      }
    }
    final sentence = block.substring(start, end.end).trim();
    if (_speakable(sentence)) yield sentence;
    start = end.end;
  }
  final rest = block.substring(start).trim();
  if (_speakable(rest)) yield rest;
}

bool _speakable(String s) => RegExp(r'[A-Za-z0-9]').hasMatch(s);
