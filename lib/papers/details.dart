import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../sync/files_widgets.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/maths.dart';

/// Confirms and removes a paper (UX §7.9.6). True when it is gone.
Future<bool> removePaper(
  BuildContext context,
  AppController app,
  String paperId,
) async {
  final yes = await confirm(
    context,
    message: [
      'Remove this paper, its pins and its conversation ${removedFrom(app)}? '
          'Notes stay in Notes.',
      ?keptByGitHubLine(app),
    ].join('\n\n'),
    action: 'Remove paper',
  );
  if (!yes) return false;
  return app.delete(
    paperId,
    () => app.studio.deletePaper(paperId: paperId),
    'The paper could not be removed.',
  );
}

/// **Remove PDF**. One that came from a file cannot be downloaded again, so that is
/// asked first. True to go ahead.
Future<bool> confirmRemovePdf(BuildContext context, PaperView view) async {
  if (view.pdfUrl != null) return true;
  return confirm(
    context,
    message: [
      "Remove this PDF? It came from a file, so it can't be downloaded "
          'again. Your pins stay.',
      ?keptByGitHubLine(AppScope.of(context)),
    ].join('\n\n'),
    action: 'Remove PDF',
  );
}

String _usedIn(PaperUse use) {
  final lecture = use.lectureId;
  if (lecture == null) return 'Used in your course';
  final step = use.stepNumber;
  return 'Used in $lecture${step == null ? '' : ' step $step'}';
}

/// What is known about a paper, and the two ways to take it off the device.
class PaperDetails extends StatefulWidget {
  const PaperDetails({
    super.key,
    required this.view,
    required this.onRemovePdf,
    required this.onRemovePaper,
  });

  final PaperView view;
  final VoidCallback onRemovePdf;
  final VoidCallback onRemovePaper;

  @override
  State<PaperDetails> createState() => _PaperDetailsState();
}

class _PaperDetailsState extends State<PaperDetails> {
  bool _more = false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = context.colors;
    final view = widget.view;
    final summary = view.summary;
    final faint = context.text.small.copyWith(color: c.ink3);
    final long = view.abstractMd.length > 280;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(plainLabel(context, summary.title), style: context.text.heading),
        const SizedBox(height: 4),
        if (summary.authors.isNotEmpty)
          Text(summary.authors.join(', '), style: context.text.label),
        Text(
          [?summary.year?.toString(), ?view.venue].join(' · '),
          style: faint,
        ),
        if (view.abstractMd.isNotEmpty) ...[
          const SizedBox(height: 12),
          if (long && !_more)
            Text(
              view.abstractMd,
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall,
            )
          else
            MarkdownView(view.abstractMd, style: context.text.bodySmall),
          if (long)
            AppButton(
              _more ? 'Less' : 'More',
              onPressed: () => setState(() => _more = !_more),
            ),
        ],
        if (view.sourceUrl case final url?)
          LinkText(
            Uri.tryParse(url)?.host ?? url,
            external: true,
            onTap: () => app.services.openUrl(url),
          ),
        for (final use in {for (final u in view.usedIn) _usedIn(u)}) ...[
          const SizedBox(height: 4),
          Text(use, style: context.text.label),
        ],
        if (view.askedInPlugin.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Asked in the plugin', style: context.text.button),
          for (final question in view.askedInPlugin)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(question, style: context.text.bodySmall),
            ),
        ],
        const SizedBox(height: 12),
        if (summary.hasPdf)
          Text('PDF · ${megabytes(summary.pdfBytes)}', style: faint),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (summary.hasPdf)
              AppButton(
                'Remove PDF',
                kind: ButtonKind.outlined,
                onPressed: widget.onRemovePdf,
              ),
            AppButton(
              'Remove paper',
              kind: ButtonKind.danger,
              onPressed: widget.onRemovePaper,
            ),
          ],
        ),
      ],
    );
  }
}
