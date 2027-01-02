/// A value as a figure says it. Ticks and ranges are the core's.
library;

/// Three figures or so, with a true minus sign.
String formatValue(double v) {
  if (v == 0 || !v.isFinite) return '0';
  final size = v.abs();
  String text;
  if (size >= 1e6 || size < 1e-3) {
    text = v.toStringAsExponential(1).replaceAll('.0e', 'e');
  } else if (size >= 1e4) {
    text = '${_trim((v / 1000).toStringAsFixed(1))}k';
  } else {
    text = _trim(
      v.toStringAsFixed(
        size >= 100
            ? 0
            : size >= 10
            ? 1
            : size >= .1
            ? 2
            : 4,
      ),
    );
  }
  if (text == '-0') return '0';
  return text.replaceAll('-', '−');
}

String _trim(String s) =>
    s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
