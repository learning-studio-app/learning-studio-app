/// A paper's or picture's page when its file isn't here (R32.10, UX §7.12): on
/// its way through sync, or to be added again.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../material/add_material.dart';
import '../src/rust/api/types.dart';
import '../sync/files_copy.dart';
import '../sync/files_widgets.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/maths.dart';
import 'copy.dart';
import 'paper_controller.dart';

class MissingFile extends StatefulWidget {
  const MissingFile({super.key, required this.paper});
  final PaperController paper;

  @override
  State<MissingFile> createState() => _MissingFileState();
}

class _MissingFileState extends State<MissingFile> {
  /// The file chosen last, in case it turns out to be another one.
  String? _chosen;

  PaperController get paper => widget.paper;

  Future<void> _addAgain() async {
    final files = paper.app.services.files;
    final path = paper.picture
        ? await files.pickMaterial()
        : await files.pickPdf();
    if (path == null) return;
    _chosen = path;
    await paper.getPdf(PaperInput.attach(paperId: paper.paperId, path: path));
  }

  /// **Add it as new material**: a PDF is the one just chosen.
  Future<void> _addAsNew() async {
    final app = paper.app;
    final from = paper.from;
    if (paper.picture) {
      if (from != null) await showAddMaterial(context, app, from);
      return;
    }
    final added = await paper.fetch.run(PaperInput.file(path: _chosen!));
    if (added == null || !mounted) return;
    await app.refresh();
    await app.openPaper(added.paperId, from: from);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([paper, paper.app, paper.fetch]),
    builder: (context, _) {
      final state = paper.app.sync.stateOf(paper.paperId);
      final coming = state == FileState.toDownload;
      final problem = paper.fetch.problem ?? paper.fetch.added?.pdfProblem;
      final different = problem?.kind == PaperProblemKind.differentFile;
      return SingleChildScrollView(
        padding: EdgeInsets.all(context.layout.margin),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  plainLabel(context, paper.summary.title),
                  style: context.text.display,
                ),
                const SizedBox(height: 16),
                if (coming) ...[
                  FileLine(paperId: paper.paperId, filled: true),
                  const FilesProgressLine(),
                ] else ...[
                  Text(
                    fileStateLine(state, paper.summary.pdfBytes) ??
                        fileStateLine(FileState.notHere, 0)!,
                    style: context.text.body,
                  ),
                  if (problem != null)
                    if (paperProblemLine(problem) case final line?)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(line, style: context.text.label),
                        ),
                      ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      AppButton(
                        'Add it again',
                        kind: ButtonKind.filled,
                        onPressed: paper.fetch.busy
                            ? null
                            : () => unawaited(_addAgain()),
                      ),
                      if (different && (!paper.picture || paper.from != null))
                        AppButton(
                          'Add as new material',
                          kind: ButtonKind.outlined,
                          onPressed: () => unawaited(_addAsNew()),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}
