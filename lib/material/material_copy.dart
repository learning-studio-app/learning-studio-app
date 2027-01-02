/// The words about the learner's own material (UX §7.12).
library;

import '../src/rust/api/types.dart';
import '../widgets/format.dart';

const slidesLine =
    'Learning Studio opens slides as PDF. In PowerPoint: File → Export → PDF. '
    'In Keynote: File → Export To → PDF. Then add the PDF here.';

const heicLine =
    "This device can't open HEIC pictures. Save it as a JPEG or PNG, then add "
    'that here.';

const cantLookLine =
    "This model can't look at pictures. Mark a part and type what it says, or "
    'choose a model that can in Settings.';

/// How the core's own answer to a question about a picture begins: with it in
/// the thread, [cantLookLine] is not said again.
const cantLookReplyStart = "I can't look at pictures";

const typedFromPicture = 'You typed this from the picture.';

const noTextLine =
    'This picture has no text the app can read. Notes on your marks are read '
    'instead.';

String materialProblemLine(PaperProblem problem) => switch (problem.kind) {
  PaperProblemKind.slides => slidesLine,
  PaperProblemKind.notMaterial =>
    'Add a PDF, or a JPEG, PNG, HEIC or WebP picture.',
  PaperProblemKind.badPicture => "That picture can't be read.",
  PaperProblemKind.tooLarge => 'That file is too large to add.',
  PaperProblemKind.noSpace =>
    problem.bytes == null
        ? 'Not enough space to save this file.'
        : 'Not enough space to save this file '
              '(needs ${megabytes(problem.bytes!)}).',
  _ => 'That did not work. Your data is unchanged.',
};

/// "3 marks · added 3 Jan 2027".
String materialLine(MaterialItem item) => [
  if (item.marks > 0) plural(item.marks, 'mark'),
  'added ${date(item.addedAt)}',
].join(' · ');
