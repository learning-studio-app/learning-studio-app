import 'dart:math' as math;

/// The markdown-lite of R5.1. Anything else stays literal text.
sealed class MdBlock {
  const MdBlock();
}

class MdParagraph extends MdBlock {
  const MdParagraph(this.text);
  final String text;
}

class MdHeading extends MdBlock {
  const MdHeading(this.level, this.text);
  final int level;
  final String text;
}

class MdCode extends MdBlock {
  const MdCode(this.language, this.code);
  final String language;
  final String code;
}

class MdList extends MdBlock {
  const MdList(this.items, {required this.ordered, this.start = 1});
  final List<String> items;
  final bool ordered;
  final int start;
}

/// A `---` line between two parts.
class MdRule extends MdBlock {
  const MdRule();
}

class MdTable extends MdBlock {
  const MdTable(this.header, this.rows);
  final List<String> header;
  final List<List<String>> rows;
}

final _fence = RegExp(r'^\s*```(\w*)\s*$');
final _heading = RegExp(r'^(#{1,4})\s+(.*)$');
final _bullet = RegExp(r'^\s*-\s+(.*)$');
final _number = RegExp(r'^\s*(\d+)\.\s+(.*)$');
final _separator = RegExp(r'^\s*\|?[\s:|-]*-[\s:|-]*\|?\s*$');

final _rule = RegExp(r'^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$');
final _quote = RegExp(r'^ {0,3}>[ \t]?(.*)$');
final _display = RegExp(r'\$\$|\\\[|\\\]');

/// [source] cut into runs of quoted lines, their `>` taken off, and the rest.
/// A `>` inside a fence or a display formula is not a quote. This comes before
/// the maths is read, so that a quoted formula reads without the signs.
List<({bool quoted, String text})> splitQuotes(String source) {
  final parts = <({bool quoted, String text})>[];
  final run = <String>[];
  var quoted = false, fenced = false, formula = false;
  void end() {
    if (run.isNotEmpty) parts.add((quoted: quoted, text: run.join('\n')));
    run.clear();
  }

  for (final line in source.replaceAll('\r\n', '\n').split('\n')) {
    final match = fenced || formula ? null : _quote.firstMatch(line);
    if ((match != null) != quoted) {
      end();
      quoted = match != null;
    }
    run.add(match == null ? line : match[1]!);
    if (match != null) continue;
    if (line.trimLeft().startsWith('```')) {
      fenced = !fenced;
    } else if (!fenced && _display.allMatches(line).length.isOdd) {
      formula = !formula;
    }
  }
  end();
  return parts;
}

bool _isTableRow(String line) => line.trimLeft().startsWith('|');

List<String> _cells(String line) {
  var s = line.trim();
  if (s.startsWith('|')) s = s.substring(1);
  if (s.endsWith('|') && !s.endsWith(r'\|')) s = s.substring(0, s.length - 1);
  final cells = <String>[];
  final buffer = StringBuffer();
  var inCode = false;
  for (var i = 0; i < s.length; i++) {
    final ch = s[i];
    if (ch == '`') inCode = !inCode;
    if (ch == r'\' && i + 1 < s.length && s[i + 1] == '|') {
      buffer.write('|');
      i++;
    } else if (ch == '|' && !inCode) {
      cells.add(buffer.toString().trim());
      buffer.clear();
    } else {
      buffer.write(ch);
    }
  }
  cells.add(buffer.toString().trim());
  return cells;
}

List<MdBlock> parseMarkdown(String source) {
  final lines = source.replaceAll('\r\n', '\n').split('\n');
  final blocks = <MdBlock>[];
  final paragraph = <String>[];
  void flush() {
    if (paragraph.isNotEmpty) blocks.add(MdParagraph(paragraph.join('\n')));
    paragraph.clear();
  }

  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    final fence = _fence.firstMatch(line);
    if (fence != null) {
      flush();
      final code = <String>[];
      i++;
      while (i < lines.length && lines[i].trim() != '```') {
        code.add(lines[i++]);
      }
      i++;
      blocks.add(MdCode(fence.group(1)!, code.join('\n')));
      continue;
    }
    final heading = _heading.firstMatch(line);
    if (heading != null) {
      flush();
      blocks.add(MdHeading(heading.group(1)!.length, heading.group(2)!));
      i++;
      continue;
    }
    if (_isTableRow(line) &&
        i + 1 < lines.length &&
        _separator.hasMatch(lines[i + 1])) {
      flush();
      final header = _cells(line);
      i += 2;
      final rows = <List<String>>[];
      while (i < lines.length && _isTableRow(lines[i])) {
        final cells = _cells(lines[i++]);
        rows.add([
          for (var c = 0; c < header.length; c++)
            c < cells.length ? cells[c] : '',
        ]);
      }
      blocks.add(MdTable(header, rows));
      continue;
    }
    if (_rule.hasMatch(line)) {
      flush();
      blocks.add(const MdRule());
      i++;
      continue;
    }
    final bullet = _bullet.firstMatch(line);
    final number = _number.firstMatch(line);
    if (bullet != null || number != null) {
      flush();
      final ordered = number != null;
      final pattern = ordered ? _number : _bullet;
      final items = <String>[];
      while (i < lines.length) {
        final match = pattern.firstMatch(lines[i]);
        if (match != null) {
          items.add(match.group(ordered ? 2 : 1)!);
        } else if (lines[i].startsWith('  ') && lines[i].trim().isNotEmpty) {
          items.last = '${items.last}\n${lines[i].trim()}';
        } else if (lines[i].trim().isEmpty &&
            i + 1 < lines.length &&
            pattern.hasMatch(lines[i + 1])) {
          // A blank line between items keeps one list.
        } else {
          break;
        }
        i++;
      }
      blocks.add(
        MdList(
          items,
          ordered: ordered,
          start: ordered ? int.parse(number.group(1)!) : 1,
        ),
      );
      continue;
    }
    if (line.trim().isEmpty) {
      flush();
    } else {
      paragraph.add(line.trimRight());
    }
    i++;
  }
  flush();
  return blocks;
}

class MdSpan {
  const MdSpan(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
  });
  final String text;
  final bool bold;
  final bool italic;
  final bool code;
}

final _inline = RegExp(
  r'`([^`]+)`'
  r'|\*\*(?=\S)((?:`[^`]*`|[^`])+?)(?<=\S)\*\*'
  r'|(?<![\w*])\*(?=[^\s*])((?:`[^`]*`|[^`*])+?)(?<=[^\s*])\*(?![\w*])',
);

const _subscript = {
  '0': '₀', '1': '₁', '2': '₂', '3': '₃', '4': '₄', //
  '5': '₅', '6': '₆', '7': '₇', '8': '₈', '9': '₉',
  'a': 'ₐ', 'e': 'ₑ', 'h': 'ₕ', 'i': 'ᵢ', 'j': 'ⱼ', 'k': 'ₖ', 'l': 'ₗ',
  'm': 'ₘ', 'n': 'ₙ', 'o': 'ₒ', 'p': 'ₚ', 'r': 'ᵣ', 's': 'ₛ', 't': 'ₜ',
  'u': 'ᵤ', 'v': 'ᵥ', 'x': 'ₓ',
};

/// A one-letter name with a one-character index, as in x_l. Longer names such
/// as `in_place` are words.
final _indexed = RegExp(
  r'(?<![A-Za-z0-9_])([A-Za-zα-ωΑ-Ω])_([0-9aehijklmnoprstuvx])(?![A-Za-z0-9_])',
);

String _subscripts(String text) =>
    text.replaceAllMapped(_indexed, (m) => '${m[1]}${_subscript[m[2]]}');

/// [text] cut off mid-reply, without the emphasis and code marks it opened and
/// never closed.
String dropOpenMarks(String text) {
  // An open fence is a code block still being written.
  if ('```'.allMatches(text).length.isOdd) return text;
  final from = math.max(0, text.lastIndexOf('\n\n'));
  final tail = text.substring(from);
  // Inside maths, closed or still being written, `*` and `` ` `` are maths.
  final words = text
      .replaceAllMapped(_maths, (m) => 'x' * m[0]!.length)
      .substring(from);
  // What is properly closed is set aside; marks left over are open.
  final closed = words.replaceAllMapped(
    RegExp('```[\\s\\S]*?```|${_inline.pattern}'),
    (m) => 'x' * m[0]!.length,
  );
  final open = <int>{
    for (final m in _openMark.allMatches(closed))
      for (var i = m.start; i < m.end; i++) i,
  };
  return text.substring(0, from) +
      String.fromCharCodes([
        for (var i = 0; i < tail.length; i++)
          if (!open.contains(i)) tail.codeUnitAt(i),
      ]);
}

/// Code first, then each way maths is written (R33.1), to its closer or, not
/// yet closed, as far as it can reach. A price is not an opener.
final _maths = RegExp(
  r'```[\s\S]*?(?:```|$(?![\s\S]))|`[^`\n]*`|\\[$\\]'
  r'|\$\$[\s\S]*?(?:\$\$|$(?![\s\S]))'
  r'|\\\[[\s\S]*?(?:\\\]|$(?![\s\S]))'
  r'|\\\([\s\S]*?(?:\\\)|\n\n|$(?![\s\S]))'
  r'|^\\begin\{((?:equation|align|gather)\*?)\}'
  r'[\s\S]*?(?:\\end\{\1\}|$(?![\s\S]))'
  r'|(?<![A-Za-z0-9])\$(?=[^\s$])(?:[^$\n]*?[^\s\\$]\$(?!\d)'
  r'|(?!\d)[^$\n]*|(?=[^$\n]*[\\^_{])[^$\n]*)',
  multiLine: true,
);

final _openMark = RegExp(r'`|\*\*|\*+$|(?<![\w*)\]])\*(?=[^\s*])');

List<MdSpan> parseInline(
  String text, {
  bool bold = false,
  bool italic = false,
}) {
  final spans = <MdSpan>[];
  var last = 0;
  void plain(String s) {
    if (s.isNotEmpty) {
      spans.add(MdSpan(_subscripts(s), bold: bold, italic: italic));
    }
  }

  for (final m in _inline.allMatches(text)) {
    plain(text.substring(last, m.start));
    if (m.group(1) != null) {
      spans.add(MdSpan(m.group(1)!, bold: bold, italic: italic, code: true));
    } else if (m.group(2) != null) {
      spans.addAll(parseInline(m.group(2)!, bold: true, italic: italic));
    } else {
      spans.addAll(parseInline(m.group(3)!, bold: bold, italic: true));
    }
    last = m.end;
  }
  plain(text.substring(last));
  return spans;
}
