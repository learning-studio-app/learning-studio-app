import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../sync/sync_controller.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import 'copy.dart';
import 'fetch.dart';

/// **Add a paper** (UX §7.9.2): full screen on a phone.
Future<void> showAddPaper(BuildContext context) => _show(context, null, null);

/// **Read** and **Read the paper** (UX §7.9.1). A saved paper opens at once;
/// the course's link is recorded either way.
Future<void> readPaper(
  BuildContext context,
  PaperRef paper, {
  String? lectureId,
  String? segmentId,
}) async {
  final app = AppScope.of(context);
  final seriesId = app.seriesId;
  if (seriesId == null) return;
  final input = PaperInput.course(
    seriesId: seriesId,
    lectureId: lectureId,
    segmentId: segmentId,
    paper: paper,
  );
  if (paper.savedPaperId case final saved?) {
    final fetch = PaperFetch(app.studio);
    final added = await fetch.run(input);
    fetch.dispose();
    await app.openPaper(added?.paperId ?? saved);
    return;
  }
  await _show(context, input, paper.title);
}

Future<void> _show(BuildContext context, PaperInput? input, String? title) {
  final app = AppScope.of(context);
  return showDialog<void>(
    context: context,
    barrierColor: const Color(0x66000000),
    builder: (context) => _AddSheet(app: app, start: input, title: title),
  );
}

class _AddSheet extends StatefulWidget {
  const _AddSheet({required this.app, this.start, this.title});
  final AppController app;

  /// A course's paper: no field, the fetch starts at once.
  final PaperInput? start;
  final String? title;

  @override
  State<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<_AddSheet> {
  late final fetch = PaperFetch(widget.app.studio);
  final _text = TextEditingController();

  /// The link typed, for **Open in browser** when nothing was saved.
  String? _link;
  String? _browse;

  @override
  void initState() {
    super.initState();
    if (widget.start case final input?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _run(input));
    }
  }

  @override
  void dispose() {
    fetch.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _run(PaperInput input) async {
    if (input case PaperInput_Link(:final text)) {
      _link = text.trim();
    }
    _browse = null;
    final added = await fetch.run(input);
    if (added == null || !mounted) return;
    if (added.pdfProblem == null) {
      final navigator = Navigator.of(context);
      navigator.pop();
      await widget.app.openPaper(added.paperId);
      return;
    }
    // Saved without its PDF: the sheet stays, and says how to get it.
    try {
      final view = await widget.app.studio.paper(paperId: added.paperId);
      _browse = view.pdfUrl ?? view.sourceUrl;
    } on StudioError {
      // The line still offers the file.
    }
    await widget.app.refresh();
    if (mounted) setState(() {});
  }

  void _add() {
    final text = _text.text.trim();
    if (text.isNotEmpty) unawaited(_run(PaperInput.link(text: text)));
  }

  Future<void> _choose() async {
    final path = await widget.app.services.files.pickPdf();
    if (path == null || !mounted) return;
    final saved = fetch.added?.paperId;
    await _run(
      saved == null
          ? PaperInput.file(path: path)
          : PaperInput.attach(paperId: saved, path: path),
    );
  }

  String get _doing {
    final received = fetch.received, total = fetch.total;
    if (received != null) {
      return total == null
          ? 'Downloading PDF · ${megabytes(received)}'
          : 'Downloading PDF · ${(received / 1e6).toStringAsFixed(1)} of '
                '${megabytes(total)}';
    }
    return switch (fetch.input) {
      PaperInput_File() || PaperInput_Attach() => 'Adding the file…',
      PaperInput_Link(:final text)
          when text.startsWith('http') && !text.contains('arxiv.org') =>
        'Getting the paper…',
      _ => 'Getting details from arXiv…',
    };
  }

  @override
  Widget build(BuildContext context) {
    final compact = context.layout.compact;
    final body = ListenableBuilder(
      listenable: fetch,
      builder: (context, _) => _body(context),
    );
    if (compact) return Dialog.fullscreen(child: SafeArea(child: body));
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: body,
      ),
    );
  }

  Widget _body(BuildContext context) {
    final c = context.colors;
    final saved = fetch.added;
    final problem = fetch.problem ?? saved?.pdfProblem;
    final line = problem == null
        ? null
        : paperProblemLine(problem, haveDetails: saved != null);
    final browse = problem != null && offersBrowser(problem)
        ? _browse ?? _link
        : null;
    // What the learner types into, unless a course chose the paper or it is
    // already saved and only its file is wanted.
    final form = widget.start == null && saved == null;
    final large = context.layout.largeText || context.layout.compact;
    final field = TextField(
      controller: _text,
      autofocus: context.layout.keys,
      enabled: !fetch.busy,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.go,
      onSubmitted: (_) => _add(),
      style: context.text.body,
      decoration: const InputDecoration(
        hintText: 'arXiv id or link, or a link to a PDF',
        hintMaxLines: 3,
        border: OutlineInputBorder(),
      ),
    );
    final add = AppButton(
      'Add',
      kind: ButtonKind.filled,
      onPressed: fetch.busy ? null : _add,
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text('Add a paper', style: context.text.heading),
                ),
              ),
              AppIconButton(
                Icons.close,
                label: 'Close',
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (widget.title case final title?) ...[
            Text(title, style: context.text.body),
            const SizedBox(height: 16),
          ],
          if (form) ...[
            if (large) ...[
              field,
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: add),
            ] else
              Row(
                children: [
                  Expanded(child: field),
                  const SizedBox(width: 12),
                  add,
                ],
              ),
            const SizedBox(height: 8),
            Text(
              'e.g. 1706.03762 · https://arxiv.org/abs/2106.09685 · '
              'https://…/paper.pdf',
              style: context.text.small.copyWith(color: c.ink3),
            ),
          ],
          if (fetch.busy) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: fetch.total == null || fetch.total == 0
                  ? (context.layout.reduceMotion ? 0 : null)
                  : fetch.received! / fetch.total!,
              semanticsLabel: 'Paper download',
            ),
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(_doing, style: context.text.label),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton('Cancel', onPressed: fetch.cancel),
            ),
          ],
          if (line != null) ...[
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              child: Text(
                line,
                style: context.text.label.copyWith(color: c.sevSevere),
              ),
            ),
            const SizedBox(height: 8),
            if (browse != null)
              Align(
                alignment: Alignment.centerLeft,
                child: AppButton(
                  'Open in browser',
                  kind: ButtonKind.outlined,
                  trailingIcon: Icons.open_in_new,
                  onPressed: () => widget.app.services.openUrl(browse),
                ),
              ),
          ],
          if (!fetch.busy) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (form) Text('or', style: context.text.label),
                AppButton(
                  'Choose a PDF file',
                  kind: ButtonKind.outlined,
                  onPressed: _choose,
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Text(
            '${_savedWhere(AppScope.of(context).sync)} Files can be added up to '
            '100 MB; those over 50 MB stay on this device.',
            style: context.text.small.copyWith(color: c.ink3),
          ),
        ],
      ),
    );
  }
}

/// Where an added paper's file goes, as things are set.
String _savedWhere(SyncController sync) =>
    sync.connected && (sync.files?.keepFiles ?? false)
    ? 'Papers are saved on this device and kept in step with your repository.'
    : 'Papers are saved on this device.';
