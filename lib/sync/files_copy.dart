/// The words about PDFs and pictures in step (R32.10, UX §7.12), in one place.
library;

import '../src/rust/api/types.dart';
import '../widgets/format.dart';

/// "12 MB", "2.2 MB", "4 GB".
String fileSize(num bytes) {
  String round(double n) =>
      n == n.roundToDouble() ? '${n.round()}' : n.toStringAsFixed(1);
  if (bytes >= 1000000000) return '${round(bytes / 1000000000)} GB';
  if (bytes >= 10000000) return '${(bytes / 1000000).round()} MB';
  return megabytes(bytes);
}

const keptByGitHub =
    "GitHub keeps a copy in your repository's history. To remove it for good, "
    'delete the repository on GitHub.';

const differentFileLine =
    "That's a different file. Add it as new material instead?";

const repositoryLarge =
    'Your repository is getting large. GitHub suggests staying under 1 GB.';

/// What the learner is told about one file; null when there is nothing to say.
String? fileStateLine(FileState? state, int bytes) => switch (state) {
  FileState.toDownload => 'Not on this device yet · ${fileSize(bytes)}',
  FileState.notHere => "This file isn't on this device. Add it again.",
  FileState.tooLarge =>
    '${fileSize(bytes)}. Too large to keep in step, so it stays on this device.',
  FileState.noRoom =>
    'Your repository is full, so this file stays on this device.',
  FileState.damaged =>
    "The copy in your repository doesn't match this file, so it wasn't kept. "
        'Add it again.',
  FileState.inStep ||
  FileState.toUpload ||
  FileState.deviceOnly ||
  null => null,
};

/// "Getting 3 files · 18 of 34 MB".
String progressLine(FilesProgress p) {
  final done = fileSize(p.doneBytes.toInt());
  final total = fileSize(p.totalBytes.toInt());
  final unit = total.split(' ').last;
  final first = done.endsWith(' $unit') ? done.split(' ').first : done;
  return '${p.upload ? 'Sending' : 'Getting'} ${plural(p.files, 'file')} · '
      '$first of $total';
}

/// The sentence of the once-only sheet.
String questionLine(FilesQuestion q) => [
  '${plural(q.files, 'file')}, ${fileSize(q.bytes.toInt())} will be uploaded '
      'to your private repository ${q.repository}.',
  if (q.tooLarge == 1) '1 file is over 50 MB and stays on this device.',
  if (q.tooLarge > 1)
    '${q.tooLarge} files are over 50 MB and stay on this device.',
].join(' ');
