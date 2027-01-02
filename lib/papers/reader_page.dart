import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../sync/files_widgets.dart';
import '../app/context.dart';
import '../lesson/ask_bar.dart';
import '../material/remove_material.dart';
import '../material/rename_material.dart';
import '../src/rust/api/types.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/markdown/markdown_view.dart';
import 'contents_sheet.dart';
import 'copy.dart';
import 'details.dart';
import 'menu.dart';
import 'paper_actions.dart';
import 'paper_chat.dart';
import 'missing_file.dart';
import 'paper_controller.dart';
import 'paper_notes.dart';
import 'picture_reading.dart';
import 'panel_place.dart';
import 'pdf_view.dart';
import '../lesson/teacher_panel.dart';
import 'text_view.dart';
import '../widgets/markdown/maths.dart';

/// **G** and the page count: asks for a page and goes there.
Future<void> showGoToPage(BuildContext context, PaperController paper) async {
  final pages = paper.pageCount;
  if (!paper.readable || pages == null) return;
  final page = await showDialog<int>(
    context: context,
    builder: (context) => _GoToPage(pages: pages),
  );
  if (page != null) paper.goToPage(page);
}

class _GoToPage extends StatefulWidget {
  const _GoToPage({required this.pages});
  final int pages;

  @override
  State<_GoToPage> createState() => _GoToPageState();
}

class _GoToPageState extends State<_GoToPage> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _go() => Navigator.pop(context, int.tryParse(_text.text.trim()));

  @override
  Widget build(BuildContext context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Go to page', style: context.text.heading),
            const SizedBox(height: 12),
            TextField(
              controller: _text,
              autofocus: true,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.go,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: context.text.body,
              decoration: InputDecoration(
                hintText: '1–${widget.pages}',
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (_) => _go(),
            ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                AppButton('Cancel', onPressed: () => Navigator.pop(context)),
                AppButton('Go', kind: ButtonKind.filled, onPressed: _go),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// The paper as the page: top bar, the pages, and the page row (UX §7.9).
class ReaderPage extends StatefulWidget {
  const ReaderPage({super.key, required this.paper});
  final PaperController paper;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  /// How far the finger has gone one way, for hiding the bars on a phone.
  double _drag = 0;

  PaperController get paper => widget.paper;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    paper.openIn(screenReader: MediaQuery.accessibleNavigationOf(context));
    _openNote();
  }

  /// The note the paper was opened for, over it.
  void _openNote() {
    if (paper.openNote == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final asked = paper;
      final note = await asked.takeNote();
      if (note != null && mounted && asked == paper) {
        unawaited(showPaperNote(context, asked, note: note));
      }
    });
  }

  @override
  void didUpdateWidget(ReaderPage old) {
    super.didUpdateWidget(old);
    if (old.paper != paper) {
      paper.openIn(screenReader: MediaQuery.accessibleNavigationOf(context));
      _openNote();
    }
  }

  void _scrolled(double down) {
    if (!context.layout.compact || context.layout.short) return;
    _drag = down.sign == _drag.sign ? _drag + down : down;
    if (_drag > 32) paper.hideChrome(true);
    if (_drag < -32) paper.hideChrome(false);
  }

  Future<void> _link(Uri uri) async {
    final host = uri.host.isEmpty ? '$uri' : uri.host;
    final open = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0x66000000),
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Open $host in your browser?', style: context.text.body),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    AppButton(
                      'Open',
                      kind: ButtonKind.filled,
                      onPressed: () => Navigator.pop(context, true),
                    ),
                    AppButton(
                      'Cancel',
                      autofocus: true,
                      onPressed: () => Navigator.pop(context, false),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (open ?? false) await paper.app.services.openUrl('$uri');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: paper,
    builder: (context, _) {
      final layout = context.layout;
      final hidden = layout.compact && !layout.short && paper.chromeHidden;
      // One bar above a picture on a phone, not three.
      final folded = toolsInTopBar(paper, layout);
      return ColoredBox(
        color: context.colors.paper,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (paper.from case final step? when !folded)
              _ForStep(step: step, paper: paper),
            if (!hidden) _TopBar(paper: paper),
            if (paper.findOpen) _FindBar(paper: paper),
            // Here, and staying here: the learner is told why.
            if (paper.readable || paper.picture)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _StaysHere(paper: paper),
              ),
            if (paper.readable && paper.scanned && !paper.bannerDismissed)
              _Banner(paper: paper),
            Expanded(key: const ValueKey('reading'), child: _reading(context)),
            if (paper.readable && !paper.picture && !hidden && !layout.short)
              _PageRow(paper: paper),
            if (paperPanelPlace(layout) == PanelPlace.bottom)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: AskBar(study: paper.chat),
              ),
            SizedBox(height: context.bottomInset),
          ],
        ),
      );
    },
  );

  Widget _reading(BuildContext context) {
    if (paper.picture) {
      return Stack(
        fit: StackFit.expand,
        children: [
          PictureReading(key: ValueKey(paper.paperId), paper: paper),
          Positioned(right: 8, bottom: 8, child: TeacherPill(paper: paper)),
        ],
      );
    }
    if (!paper.hasPdf) {
      final coming =
          paper.app.sync.stateOf(paper.paperId) == FileState.toDownload;
      return coming || paper.summary.yours
          ? MissingFile(paper: paper)
          : _NoPdf(paper: paper);
    }
    if (paper.problem != null) return _Unopenable(paper: paper);
    final c = context.colors;
    final pdf = paper.pdf;
    return ColoredBox(
      color: c.sunken,
      child: Listener(
        onPointerMove: (e) {
          if (e.kind == PointerDeviceKind.touch) _scrolled(-e.delta.dy);
        },
        onPointerPanZoomUpdate: (e) => _scrolled(-e.panDelta.dy),
        onPointerSignal: (e) {
          if (e is PointerScrollEvent) _scrolled(e.scrollDelta.dy);
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Kept while Text view lies over it: the page, the outline and
            // the words all come from this view.
            ExcludeSemantics(
              excluding: paper.textView,
              child: Semantics(
                container: true,
                explicitChildNodes: true,
                label:
                    'Page ${paper.page} of ${paper.pageCount ?? '?'}, image '
                    'of the page. Text view available.',
                // The words stay legible under a selection.
                child: _Selectable(
                  child: ListenableBuilder(
                    listenable: paper.chat,
                    builder: (context, _) => PdfView(
                      key: ValueKey('${paper.paperId}:${paper.file}'),
                      path: paper.view.pdfPath!,
                      controller: pdf,
                      initialPage: paper.openAt ?? paper.summary.currentPage,
                      initialZoom: paper.view.zoom,
                      pins: paper.chat.shownPins,
                      notes: paper.noteMarks,
                      onNoteTap: (id) {
                        final note = paper.noteById(id);
                        if (note != null) {
                          showPaperNote(context, paper, note: note);
                        }
                      },
                      selectionActions: (context, selection) =>
                          SelectionActions(paper: paper, selection: selection),
                      onSelection: (selection) {
                        if (selection != null) paper.tapPin(null);
                      },
                      onPinTap: (pin) {
                        if (pin.pinId != attachedPin) paper.tapPin(pin);
                      },
                      onExternalLink: _link,
                      onPosition: paper.onPosition,
                      onProblem: paper.onProblem,
                    ),
                  ),
                ),
              ),
            ),
            if (paper.textView) PaperTextView(paper: paper),
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Under an open sheet they would be hidden: they stand on it.
                  ListenableBuilder(
                    listenable: paper.chat,
                    builder: (context, _) => paper.chat.askOpen
                        ? const SizedBox.shrink()
                        : ReaderFloats(paper: paper),
                  ),
                  TeacherPill(paper: paper),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A file that is here and nowhere else, with why.
class _StaysHere extends StatelessWidget {
  const _StaysHere({required this.paper});
  final PaperController paper;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: paper.app,
    builder: (context, _) {
      final state = paper.app.sync.stateOf(paper.paperId);
      const here = [FileState.tooLarge, FileState.noRoom, FileState.deviceOnly];
      return here.contains(state)
          ? FileLine(paperId: paper.paperId)
          : const SizedBox.shrink();
    },
  );
}

/// Which step this was opened for, and the way back to it.
class _ForStep extends StatelessWidget {
  const _ForStep({required this.step, required this.paper});
  final MaterialStep step;
  final PaperController paper;

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.markTint,
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 8),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              step.stepNumber == null
                  ? 'For ${step.lectureId}'
                  : 'For step ${step.stepNumber} of ${step.lectureId}',
              style: context.text.label,
            ),
            AppButton(
              'Back to the lesson',
              icon: Icons.arrow_back,
              onPressed: paper.app.back,
            ),
          ],
        ),
      ),
    ),
  );
}

/// The way back, and what can be done with the pin in hand.
class ReaderFloats extends StatelessWidget {
  const ReaderFloats({super.key, required this.paper});
  final PaperController paper;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([paper, paper.pdf]),
    builder: (context, _) {
      final pdf = paper.pdf;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pdf.backPage case final back?)
            _Floating(
              children: [
                AppButton(
                  'Back to page $back',
                  icon: Icons.undo,
                  onPressed: pdf.goBack,
                ),
              ],
            ),
          if (paper.tappedPin case final pin?)
            _PinBar(paper: paper, pin: pin)
          else if (paper.justPinned != null && pdf.selection == null)
            _Floating(children: [_Pinned(paper: paper)]),
        ],
      );
    },
  );
}

class _Selectable extends StatelessWidget {
  const _Selectable({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // A tint light enough to read through: the page is white in both themes.
    const tint = Color(0x403D7CC9);
    return Theme(
      data: Theme.of(context).copyWith(
        textSelectionTheme: Theme.of(context).textSelectionTheme
            .copyWith(selectionColor: tint),
      ),
      child: DefaultSelectionStyle(selectionColor: tint, child: child),
    );
  }
}

/// A raised strip over the page: radius 12, a strong rule and a shadow.
class _Floating extends StatelessWidget {
  const _Floating({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Material(
      color: context.colors.surface,
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: context.colors.ruleStrong),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: children,
        ),
      ),
    ),
  );
}

class _Pinned extends StatelessWidget {
  const _Pinned({required this.paper});
  final PaperController paper;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const SizedBox(width: 12),
      Flexible(
        child: Semantics(
          liveRegion: true,
          child: Text('Pinned ✓ ·', style: context.text.label),
        ),
      ),
      AppButton(
        'Undo',
        onPressed: () {
          paper.removePin(paper.justPinned!);
          paper.pdf.clearSelection();
        },
      ),
    ],
  );
}

/// The row over a selection.
class SelectionActions extends StatelessWidget {
  const SelectionActions({
    super.key,
    required this.paper,
    required this.selection,
  });

  final PaperController paper;
  final PdfSelection selection;

  Attached get _passage => Attached(
    page: selection.page,
    text: selection.text,
    rects: selection.rects,
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([paper, paper.app]),
    builder: (context, _) {
      final model = paper.chat.hasModel;
      return Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Selection actions',
        child: _Floating(
          children: paper.justPinned != null
              ? [_Pinned(paper: paper)]
              : [
                  AppButton('Ask', onPressed: () => paper.chat.about(_passage)),
                  AppButton(
                    'Explain',
                    onPressed: model
                        ? () => paper.chat.about(
                            _passage,
                            PaperFocus.explainAtLevel,
                          )
                        : null,
                  ),
                  if (paper.isPinned(selection.page, selection.text))
                    const AppButton(
                      'Pinned',
                      icon: Icons.check,
                      onPressed: null,
                    )
                  else
                    AppButton(
                      'Pin',
                      onPressed: () => paper.pin(
                        selection.page,
                        selection.text,
                        selection.rects,
                      ),
                    ),
                  AppButton(
                    'Note',
                    onPressed: () {
                      paper.pdf.clearSelection();
                      showPaperNote(
                        context,
                        paper,
                        page: selection.page,
                        quote: selection.text,
                      );
                    },
                  ),
                  AppButton(
                    'Copy',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: selection.text));
                      paper.pdf.clearSelection();
                    },
                  ),
                  PaperMenu(
                    label: 'More',
                    icon: Icons.more_horiz,
                    entries: moreEntries(
                      paper.chat,
                      (focus) => paper.chat.about(_passage, focus),
                    ),
                  ),
                  if (!model) const NeedsModel(),
                ],
        ),
      );
    },
  );
}

class _PinBar extends StatelessWidget {
  const _PinBar({required this.paper, required this.pin});
  final PaperController paper;
  final PaperPin pin;

  @override
  Widget build(BuildContext context) => _Floating(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(
          pin.quote.isEmpty ? 'p. ${pin.page} · whole page' : '❝ ${pin.quote}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.text.bodySmall,
          semanticsLabel: 'pinned passage',
        ),
      ),
      AppButton(
        'Ask',
        onPressed: () {
          paper.tapPin(null);
          paper.chat.about(
            Attached(
              page: pin.page,
              text: pin.quote,
              rects: pin.rects,
              pinId: pin.pinId,
            ),
          );
        },
      ),
      AppButton(
        'Note',
        onPressed: () {
          paper.tapPin(null);
          showPaperNote(context, paper, page: pin.page, quote: pin.quote);
        },
      ),
      AppButton('Remove pin', onPressed: () => paper.removePin(pin.pinId)),
      AppIconButton(
        Icons.close,
        label: 'Close',
        onPressed: () => paper.tapPin(null),
      ),
    ],
  );
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.paper});
  final PaperController paper;

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final compact = layout.compact;
    final readable = paper.readable;
    final view = paper.view;
    final folded = toolsInTopBar(paper, layout);
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.colors.rule)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          AppIconButton(
            folded && paper.from != null
                ? Icons.arrow_back
                : Icons.chevron_left,
            label: folded && paper.from != null ? 'Back to the lesson' : 'Back',
            onPressed: paper.app.back,
          ),
          if (!compact)
            AppIconButton(
              Icons.list,
              label: 'Contents',
              shortcut: 'O',
              onPressed: () => showContents(context, paper),
            ),
          if (folded)
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.spaceEvenly,
                children: pictureTools(context, paper, icons: false),
              ),
            )
          else
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Semantics(
                  header: true,
                  child: Text(
                    plainLabel(context, view.summary.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: 1.5),
                    style: weighted(context.text.body, FontWeight.w600),
                  ),
                ),
              ),
            ),
          if (readable) ...[
            if (layout.short) ...[
              _Turn(paper: paper, step: -1),
              _Count(paper: paper),
              _Turn(paper: paper, step: 1),
            ] else if (!(compact && layout.largeText))
              _Count(paper: paper),
            if (!compact)
              AppIconButton(
                Icons.search,
                label: 'Find in paper',
                shortcut: 'Ctrl/⌘+F',
                selected: paper.findOpen,
                onPressed: paper.findOpen ? paper.closeFind : paper.openFind,
              ),
          ],
          PaperMenu(
            label: 'Paper menu',
            entries: [
              if (compact) ('Contents', () => showContents(context, paper)),
              if (readable) ...[
                if (compact) ('Find', paper.openFind),
                ('Pin page', () => paper.pin(paper.page, '', const [])),
                (paper.textView ? 'Page view' : 'Text view', paper.toggleText),
              ],
              ('Details', () => showContents(context, paper, details: true)),
              if (!paper.picture)
                (
                  'Set status',
                  () async {
                    final status = await pickStatus(context);
                    if (status != null) await paper.setStatus(status);
                  },
                ),
              if (view.sourceUrl ?? view.pdfUrl case final url?)
                (
                  'Open original in browser',
                  () => paper.app.services.openUrl(url),
                ),
              if (view.summary.hasPdf && !view.summary.yours)
                ('Remove PDF', () => _removePdf(context, paper)),
              if (paper.picture)
                (
                  'Rename',
                  () async {
                    if (await askRename(context, paper.app, view.summary)) {
                      await paper.reload();
                    }
                  },
                ),
              if (view.summary.yours)
                (
                  'Delete the material',
                  () async {
                    final app = paper.app;
                    if (await deleteMaterial(context, app, view.summary)) {
                      app.back();
                    }
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "6 / 15"; tapping asks for a page.
class _Count extends StatelessWidget {
  const _Count({required this.paper, this.words});
  final PaperController paper;

  /// How the count reads here, when not "6 / 15".
  final String? words;

  @override
  Widget build(BuildContext context) {
    final pages = paper.pageCount;
    if (pages == null) return const SizedBox.shrink();
    return Tappable(
      onTap: () => showGoToPage(context, paper),
      label: 'Page ${paper.page} of $pages, go to page',
      alignment: Alignment.center,
      minWidth: 48,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          words ?? '${paper.page} / $pages',
          maxLines: 1,
          textScaler: MediaQuery.textScalerOf(context)
              .clamp(maxScaleFactor: 1.5),
          style: context.text.label,
        ),
      ),
    );
  }
}

/// Previous or next page, with the number it goes to.
class _Turn extends StatelessWidget {
  const _Turn({required this.paper, required this.step});
  final PaperController paper;
  final int step;

  @override
  Widget build(BuildContext context) {
    final to = paper.page + step;
    final there = to >= 1 && to <= (paper.pageCount ?? 0);
    final color = there ? context.colors.ink2 : context.colors.ruleStrong;
    final arrow = Icon(
      step < 0 ? Icons.chevron_left : Icons.chevron_right,
      color: color,
    );
    final number = Text(
      there ? '$to' : '',
      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
      style: context.text.label.copyWith(color: color),
    );
    return Tappable(
      onTap: there ? () => paper.goToPage(to) : null,
      label: step < 0 ? 'Previous page' : 'Next page',
      alignment: Alignment.center,
      minWidth: 56,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: step < 0 ? [arrow, number] : [number, arrow],
      ),
    );
  }
}

class _PageRow extends StatelessWidget {
  const _PageRow({required this.paper});
  final PaperController paper;

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final compact = layout.compact;
    final pages = paper.pageCount;
    final status = paper.summary.status;
    final count = _Count(
      paper: paper,
      words: pages == null
          ? null
          : compact
          ? layout.largeText
                ? '${paper.page}/$pages'
                : '${paper.page} of $pages'
          : 'Page ${paper.page} of $pages',
    );
    return Container(
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: Border(top: BorderSide(color: context.colors.rule)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          _Turn(paper: paper, step: -1),
          Expanded(child: Center(child: count)),
          _Turn(paper: paper, step: 1),
          if (!compact) ...[
            const SizedBox(width: 16),
            PaperMenu(
              label: 'Reading status',
              selected: statusLabel(status),
              entries: [
                for (final s in ReadingStatus.values)
                  (statusLabel(s), () => paper.setStatus(s)),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: Text(
                  '${statusLabel(status)} ▾',
                  style: context.text.label,
                ),
              ),
            ),
          ] else if (!layout.largeText)
            AppIconButton(
              Icons.text_fields,
              label: paper.textView ? 'Page view' : 'Text view',
              selected: paper.textView,
              onPressed: paper.toggleText,
            ),
        ],
      ),
    );
  }
}

class _FindBar extends StatefulWidget {
  const _FindBar({required this.paper});
  final PaperController paper;

  @override
  State<_FindBar> createState() => _FindBarState();
}

class _FindBarState extends State<_FindBar> {
  final _text = TextEditingController();

  PaperController get paper => widget.paper;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!enter) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      HardwareKeyboard.instance.isShiftPressed
          ? paper.pdf.findPrevious()
          : paper.pdf.findNext();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: paper.pdf,
    builder: (context, _) {
      final pdf = paper.pdf;
      final index = pdf.matchIndex;
      final state = paper.scanned
          ? 'This PDF has no text to search.'
          : pdf.matchCount > 0
          ? '${(index ?? 0) + 1} of ${pdf.matchCount}'
          : _text.text.isEmpty || pdf.finding
          ? ''
          : 'No matches';
      final some = pdf.matchCount > 0;
      return Container(
        decoration: BoxDecoration(
          color: context.colors.surface,
          border: Border(bottom: BorderSide(color: context.colors.rule)),
        ),
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.end,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Focus(
                onKeyEvent: _key,
                skipTraversal: true,
                canRequestFocus: false,
                child: TextField(
                  controller: _text,
                  focusNode: paper.findFocus,
                  autofocus: true,
                  enabled: !paper.scanned,
                  textInputAction: TextInputAction.search,
                  style: context.text.label,
                  decoration: const InputDecoration(
                    hintText: 'Find in paper',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) {
                    value.isEmpty ? pdf.endFind() : pdf.find(value);
                    setState(() {});
                  },
                  // Keeps the field: Enter again is the next match.
                  onEditingComplete: () {},
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(state, style: context.text.meta),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIconButton(
                  Icons.keyboard_arrow_up,
                  label: 'Previous match',
                  onPressed: some ? pdf.findPrevious : null,
                ),
                AppIconButton(
                  Icons.keyboard_arrow_down,
                  label: 'Next match',
                  onPressed: some ? pdf.findNext : null,
                ),
                AppIconButton(
                  Icons.close,
                  label: 'Close find',
                  onPressed: paper.closeFind,
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

class _Banner extends StatelessWidget {
  const _Banner({required this.paper});
  final PaperController paper;

  @override
  Widget build(BuildContext context) => Container(
    color: context.colors.markTint,
    padding: const EdgeInsets.only(left: 16),
    child: Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'This PDF is scanned images. You can read and pin pages; '
              'selecting, searching and text view need a PDF with text.',
              style: context.text.label,
            ),
          ),
        ),
        AppIconButton(
          Icons.close,
          label: 'Dismiss',
          onPressed: paper.dismissBanner,
        ),
      ],
    ),
  );
}

/// The progress or refusal of a download or a chosen file, in place.
List<Widget> _fetching(BuildContext context, PaperController paper) {
  final fetch = paper.fetch;
  final problem = fetch.problem ?? fetch.added?.pdfProblem;
  final line = problem == null
      ? null
      : paperProblemLine(problem, haveDetails: true);
  final url = paper.view.pdfUrl ?? paper.view.sourceUrl;
  return [
    if (fetch.busy) ...[
      LinearProgressIndicator(
        value: fetch.total == null || fetch.total == 0
            ? (context.layout.reduceMotion ? 0 : null)
            : fetch.received! / fetch.total!,
        semanticsLabel: 'Paper download',
      ),
      const SizedBox(height: 8),
      Text(
        fetch.total == null
            ? 'Downloading PDF'
            : 'Downloading PDF · '
                  '${(fetch.received! / 1e6).toStringAsFixed(1)} of '
                  '${megabytes(fetch.total!)}',
        style: context.text.label,
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: AppButton('Cancel', onPressed: fetch.cancel),
      ),
    ],
    if (line != null) ...[
      Semantics(
        liveRegion: true,
        child: Text(
          line,
          style: context.text.label.copyWith(color: context.colors.sevSevere),
        ),
      ),
      if (url != null && offersBrowser(problem!))
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton(
            'Open in browser',
            trailingIcon: Icons.open_in_new,
            onPressed: () => paper.app.services.openUrl(url),
          ),
        ),
      const SizedBox(height: 8),
    ],
  ];
}

Future<void> _removePdf(BuildContext context, PaperController paper) async {
  if (await confirmRemovePdf(context, paper.view)) await paper.removePdf();
}

Future<void> _chooseFile(PaperController paper) async {
  final path = await paper.app.services.files.pickPdf();
  if (path == null) return;
  await paper.getPdf(PaperInput.attach(paperId: paper.paperId, path: path));
}

class _Page extends StatelessWidget {
  const _Page({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.all(context.layout.margin),
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

class _NoPdf extends StatelessWidget {
  const _NoPdf({required this.paper});
  final PaperController paper;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: paper,
    builder: (context, _) {
      final view = paper.view;
      final summary = view.summary;
      return _Page(
        children: [
          Text(plainLabel(context, summary.title), style: context.text.display),
          const SizedBox(height: 8),
          if (summary.authors.isNotEmpty)
            Text(summary.authors.join(', '), style: context.text.label),
          if (view.abstractMd.isNotEmpty) ...[
            const SizedBox(height: 16),
            MarkdownView(view.abstractMd),
          ],
          const Rule(space: 16),
          Text('No PDF saved for this paper.', style: context.text.body),
          const SizedBox(height: 12),
          ..._fetching(context, paper),
          if (!paper.fetch.busy)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (view.pdfUrl != null)
                  AppButton(
                    'Download PDF',
                    kind: ButtonKind.filled,
                    onPressed: () => paper.getPdf(
                      PaperInput.download(paperId: paper.paperId),
                    ),
                  ),
                AppButton(
                  'Choose a PDF file',
                  kind: ButtonKind.outlined,
                  onPressed: () => _chooseFile(paper),
                ),
              ],
            ),
        ],
      );
    },
  );
}

class _Unopenable extends StatelessWidget {
  const _Unopenable({required this.paper});
  final PaperController paper;

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      Text(
        "This PDF can't be opened (it is "
        '${paper.problem == PdfOpenProblem.passwordProtected ? 'password-protected' : 'damaged'}'
        ').',
        style: context.text.body,
      ),
      const SizedBox(height: 16),
      ..._fetching(context, paper),
      if (!paper.fetch.busy)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            AppButton(
              'Choose another file',
              kind: ButtonKind.filled,
              onPressed: () => _chooseFile(paper),
            ),
            AppButton(
              'Remove PDF',
              kind: ButtonKind.outlined,
              onPressed: () => _removePdf(context, paper),
            ),
          ],
        ),
    ],
  );
}
