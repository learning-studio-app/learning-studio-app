import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/loader.dart';
import 'add_paper.dart';
import 'copy.dart';
import 'details.dart';
import 'menu.dart';
import '../widgets/markdown/maths.dart';

/// Library → Papers (UX §7.9.1).
class LibraryPapers extends StatelessWidget {
  const LibraryPapers({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          children: [
            Semantics(
              header: true,
              child: Text('Papers', style: context.text.heading),
            ),
            AppButton(
              'Add a paper',
              kind: ButtonKind.outlined,
              icon: Icons.add,
              onPressed: () => showAddPaper(context),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Loader<List<PaperSummary>>(
          id: 'papers',
          version: app.version,
          load: app.studio.papers,
          builder: (context, papers) => papers.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'No papers yet. Add one by arXiv id, link or file, or open '
                    'one from a lesson.',
                    style: context.text.label.copyWith(
                      color: context.colors.ink2,
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < papers.length; i++) ...[
                      if (i > 0) const Rule(),
                      _Row(papers[i]),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.paper);
  final PaperSummary paper;

  Future<void> _details(BuildContext context, AppController app) async {
    final PaperView view;
    try {
      view = await app.studio.paper(paperId: paper.paperId);
    } on StudioError catch (e) {
      app.handle(e);
      return;
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierColor: const Color(0x66000000),
      builder: (dialog) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PaperDetails(
                  view: view,
                  onRemovePdf: () async {
                    if (!await confirmRemovePdf(dialog, view)) return;
                    if (dialog.mounted) Navigator.pop(dialog);
                    await _removePdf(app);
                  },
                  onRemovePaper: () async {
                    final navigator = Navigator.of(dialog);
                    if (await removePaper(dialog, app, paper.paperId)) {
                      navigator.pop();
                    }
                  },
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: AppButton(
                    'Close',
                    autofocus: true,
                    onPressed: () => Navigator.pop(dialog),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _removeFromRow(BuildContext context, AppController app) async {
    final PaperView view;
    try {
      view = await app.studio.paper(paperId: paper.paperId);
    } on StudioError catch (e) {
      app.handle(e);
      return;
    }
    if (!context.mounted || !await confirmRemovePdf(context, view)) return;
    await _removePdf(app);
  }

  Future<void> _removePdf(AppController app) => app.mutate(
    () => app.studio.removePaperPdf(paperId: paper.paperId),
    'The PDF could not be removed.',
  );

  Future<void> _status(BuildContext context, AppController app) async {
    final status = await pickStatus(context);
    if (status == null) return;
    await app.mutate(
      () => app.studio.setPaperStatus(paperId: paper.paperId, status: status),
      'The status could not be saved.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = context.colors;
    final faint = context.text.small.copyWith(color: c.ink3);
    final reading = paper.status == ReadingStatus.reading;
    final byline = paperByline(paper);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Tappable(
            onTap: paper.unreadable ? null : () => app.openPaper(paper.paperId),
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    plainLabel(context, paper.title),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.heading,
                  ),
                  const SizedBox(height: 4),
                  if (paper.unreadable)
                    Text(
                      'Its record cannot be read. It can only be removed.',
                      style: context.text.label.copyWith(color: c.sevSevere),
                    )
                  else ...[
                    if (byline.isNotEmpty)
                      Text(byline, style: context.text.meta),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 16,
                      children: [
                        Text(
                          '${statusLabel(paper.status)}'
                          '${reading ? ' p. ${paper.currentPage}' : ''}',
                          style: context.text.label,
                        ),
                        Text(pdfSizeLine(paper), style: faint),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        PaperMenu(
          label: plainLabel(context, 'Actions for ${paper.title}'),
          icon: Icons.more_horiz,
          entries: [
            if (!paper.unreadable) ...[
              ('Details', () => _details(context, app)),
              ('Set status', () => _status(context, app)),
              if (paper.hasPdf)
                ('Remove PDF', () => _removeFromRow(context, app)),
            ],
            ('Remove paper', () => removePaper(context, app, paper.paperId)),
          ],
        ),
      ],
    );
  }
}
