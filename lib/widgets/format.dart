/// `h:mm` of planned lecture minutes.
String clock(double minutes) {
  final m = minutes.round();
  return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';
}

String mins(double minutes) => '${minutes.round()} min';

/// A size in words: KB for what would otherwise read as 0.0 MB.
String megabytes(num bytes) {
  if (bytes > 0 && bytes < 100000) {
    return '${(bytes / 1000).ceil()} KB';
  }
  return '${(bytes / 1000000).toStringAsFixed(1)} MB';
}

String timecode(double seconds) {
  final s = seconds.floor();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

String plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : many ?? '${one}s'}';

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String date(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  return d == null ? '' : '${d.day} ${_months[d.month - 1]} ${d.year}';
}

/// "today", "tomorrow", "in 4 days".
String dueIn(String iso, DateTime now) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return 'later';
  final days = DateTime(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime(now.year, now.month, now.day)).inDays;
  if (days <= 0) return 'today';
  if (days == 1) return 'tomorrow';
  return 'in $days days';
}
