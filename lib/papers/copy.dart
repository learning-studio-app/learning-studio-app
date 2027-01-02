import '../src/rust/api/types.dart';
import '../sync/files_copy.dart';
import '../widgets/format.dart';

/// The words and marks of UX §7.9, in one place.
const statusMarks = {
  ReadingStatus.queued: '○',
  ReadingStatus.reading: '◐',
  ReadingStatus.studied: '✓',
  ReadingStatus.implemented: '✓✓',
};

const statusWords = {
  ReadingStatus.queued: 'Queued',
  ReadingStatus.reading: 'Reading',
  ReadingStatus.studied: 'Studied',
  ReadingStatus.implemented: 'Implemented',
};

String statusLabel(ReadingStatus status) =>
    '${statusMarks[status]} ${statusWords[status]}';

/// "Vaswani et al. · 2017 · 15 pages", with only what is known.
String paperByline(PaperSummary paper) => [
  if (paper.authors.isNotEmpty)
    '${paper.authors.first.split(' ').last}'
        '${paper.authors.length > 1 ? ' et al.' : ''}',
  ?paper.year?.toString(),
  if (paper.totalPages case final pages?) plural(pages, 'page'),
].join(' · ');

String pdfSizeLine(PaperSummary paper) =>
    paper.hasPdf ? 'PDF · ${megabytes(paper.pdfBytes)}' : 'No PDF yet';

/// The limits are 100 MiB for a chosen file and 50 MiB for a link (R29.6), so
/// sizes against them are counted the same way.
String _size(int bytes) {
  final mb = bytes / (1 << 20);
  return '${mb >= 10 ? mb.ceil() : mb.toStringAsFixed(1)} MB';
}

/// The exact line for a refused add (UX §7.9.2). [haveDetails] when the paper
/// was saved and only its PDF was not.
String? paperProblemLine(PaperProblem problem, {bool haveDetails = false}) {
  final reason = switch (problem.kind) {
    PaperProblemKind.webPage => 'it sent a web page',
    PaperProblemKind.refused =>
      problem.status == null ? 'it said no' : 'it said no: ${problem.status}',
    PaperProblemKind.timedOut => 'it took too long',
    PaperProblemKind.tooManyRedirects => 'it redirected too many times',
    _ => null,
  };
  if (reason != null) {
    final host = problem.host ?? 'the site';
    final start = haveDetails
        ? 'I have the details but $host'
        : problem.host ?? 'The site';
    return "$start didn't give me the PDF ($reason). Open it in your browser, "
        'save the PDF, then choose the file.';
  }
  return switch (problem.kind) {
    PaperProblemKind.notAnAddress => "That isn't an arXiv id or an https link.",
    PaperProblemKind.notPublic =>
      'I only fetch papers over https from public sites. '
          'Choose the file instead.',
    PaperProblemKind.offline =>
      "You're offline. Saved papers still open. To add one now, choose a PDF "
          'file.',
    PaperProblemKind.noSuchArxivId => 'arXiv has no paper with that id.',
    PaperProblemKind.tooLarge => _tooLargeLine(problem.bytes),
    PaperProblemKind.notPdf => "That file isn't a PDF.",
    PaperProblemKind.differentFile => differentFileLine,
    PaperProblemKind.noSpace =>
      problem.bytes == null
          ? 'Not enough space to save this PDF.'
          : 'Not enough space to save this PDF '
                '(needs ${megabytes(problem.bytes!)}).',
    PaperProblemKind.cancelled => null,
    _ => 'That did not work. Your data is unchanged.',
  };
}

/// A file is refused over 100 MiB. A link is over from 50 MiB, and the file can
/// then be chosen instead.
String _tooLargeLine(int? bytes) {
  if (bytes != null && bytes > 100 << 20) {
    return 'This PDF is ${_size(bytes)}. Files can be added up to 100 MB.';
  }
  final size = bytes == null ? 'over 50 MB' : _size(bytes);
  return 'This PDF is $size, too large to fetch from a link. Save it in your '
      'browser, then choose the file. Files can be added up to 100 MB; those '
      'over 50 MB stay on this device.';
}

/// Whether the learner can get round it by fetching the file themselves.
bool offersBrowser(PaperProblem problem) => const {
  PaperProblemKind.webPage,
  PaperProblemKind.refused,
  PaperProblemKind.timedOut,
  PaperProblemKind.tooManyRedirects,
}.contains(problem.kind);
