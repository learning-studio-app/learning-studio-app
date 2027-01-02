/// The paper's pages (R29): the only file that knows which PDF viewer draws them.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show CustomSemanticsAction;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import 'page_text.dart';

/// The highlight of the passage a message is about; not a pin of the learner's.
const attachedPin = '__attached';

/// A note on a page: its passage where that is known, else the page as a whole.
class PageNote {
  const PageNote(this.id, this.page, this.rects);

  final String id;
  final int page;
  final List<PageRect> rects;
}

/// Why a saved file cannot be shown.
enum PdfOpenProblem { passwordProtected, damaged, missing }

/// A passage the reader has selected, on one page.
class PdfSelection {
  const PdfSelection(this.page, this.text, this.rects);

  final int page;
  final String text;

  /// One per line, as fractions of the page from its top left corner.
  final List<PageRect> rects;
}

/// Drives a [PdfView] and says where it is. Keys and buttons are the caller's.
class PdfViewController extends ChangeNotifier {
  _PdfViewState? _view;
  bool _disposed = false;

  bool get ready => _view?._ready ?? false;
  int get page => _view?._page ?? 1;
  int get pageCount => ready ? _view!._viewer.pageCount : 0;
  double get zoom => ready ? _view!._viewer.currentZoom : 1;

  /// The file's contents list, in reading order, children after their parent.
  List<OutlineEntry> get outline => _view?._outline ?? const [];

  int get matchCount => _view?._search.matches.length ?? 0;

  /// 0-based.
  int? get matchIndex => _view?._search.currentIndex;
  bool get finding => _view?._search.isSearching ?? false;

  /// The page an internal link was followed from.
  int? get backPage => _view?._backPage;

  PdfSelection? get selection => _view?._selection;

  Future<void> goToPage(int page) async => _view?._goToPage(page);

  /// Down by [viewports] heights of the view; up when negative.
  Future<void> scrollBy(double viewports) async => _view?._scrollBy(viewports);

  Future<void> zoomIn() async => _view?._zoom(up: true);
  Future<void> zoomOut() async => _view?._zoom(up: false);
  Future<void> fitWidth() async => _view?._fitWidth();

  void find(String query) => _view?._find(query);
  Future<void> findNext() async => _view?._step(1);
  Future<void> findPrevious() async => _view?._step(-1);
  void endFind() => _view?._find('');

  Future<void> goBack() async => _view?._goBack();
  void dismissBack() => _view?._setBack(null);

  Future<void> clearSelection() async => _view?._clearSelection();

  /// Offers the way back to [page], as after a link.
  void offerBack(int page) => _view?._setBack(page);

  /// Brings [rects] of [page] into the upper half of the view, where a sheet
  /// over the lower half leaves them in sight. The zoom stays.
  Future<void> reveal(int page, List<PageRect> rects) async =>
      _view?._reveal(page, rects);

  /// The lines of [page] with their places, as fractions of the page.
  Future<List<TextBlock>> pageBlocks(int page) async =>
      await _view?._pageBlocks(page) ?? const [];

  /// `null` until the file is open.
  Future<PageText?> pageText(int page) async => _view?._pageText(page);

  /// Where [quote] is on [page], one rectangle per line; empty when the page's
  /// text does not hold it.
  Future<List<PageRect>> locate(int page, String quote) async =>
      await _view?._locate(page, quote) ?? const [];

  /// No page has any text to speak of: the paper is pictures.
  Future<bool> isScanned() async => await _view?._isScanned() ?? false;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class PdfView extends StatefulWidget {
  const PdfView({
    super.key,
    required this.path,
    required this.controller,
    this.initialPage = 1,
    this.initialZoom,
    this.pins = const [],
    this.notes = const [],
    this.onNoteTap,
    this.selectionActions,
    this.onSelection,
    this.onPinTap,
    this.onExternalLink,
    this.onPosition,
    this.onProblem,
    this.invertPages = false,
  });

  /// The widest a page is drawn at fit width.
  static const maxPageWidth = 960.0;

  /// Room between pages, and around them.
  static const gap = 12.0;

  final String path;
  final PdfViewController controller;
  final int initialPage;
  final double? initialZoom;
  final List<PaperPin> pins;

  /// Marked by a sign in the margin and a broken line under the passage.
  final List<PageNote> notes;
  final ValueChanged<String>? onNoteTap;

  /// The actions for a selection, placed beside it and never over it.
  final Widget Function(BuildContext, PdfSelection)? selectionActions;
  final ValueChanged<PdfSelection?>? onSelection;
  final ValueChanged<PaperPin>? onPinTap;

  /// A web link was tapped. The view itself never opens anything.
  final ValueChanged<Uri>? onExternalLink;

  /// Where the reader is, a moment after it stops changing.
  final void Function(int page, int pages, double zoom)? onPosition;
  final ValueChanged<PdfOpenProblem>? onProblem;

  /// Pages stay white in both themes unless asked for.
  final bool invertPages;

  @override
  State<PdfView> createState() => _PdfViewState();
}

class _PdfViewState extends State<PdfView> {
  PdfViewerController _viewer = PdfViewerController();
  late PdfTextSearcher _search = _newSearcher();

  bool _ready = false;
  bool _missing = false;
  bool _reported = false;
  int _page = 1;
  int? _backPage;
  List<OutlineEntry> _outline = const [];
  PdfSelection? _selection;

  /// Bumped so that a slow answer about an older selection or file is dropped.
  int _selectionAsked = 0;
  Timer? _settle;
  (int, int, double)? _told;

  PdfTextSearcher _newSearcher() =>
      PdfTextSearcher(_viewer)..addListener(_searched);

  @override
  void initState() {
    super.initState();
    _attach();
    _open();
  }

  @override
  void didUpdateWidget(PdfView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller._view == this) old.controller._view = null;
      _attach();
    }
    if (old.path != widget.path) {
      _flush();
      _search.removeListener(_searched);
      _search.dispose();
      _viewer = PdfViewerController();
      _search = _newSearcher();
      _ready = _reported = false;
      _backPage = null;
      _selection = null;
      _selectionAsked++;
      _outline = const [];
      _told = null;
      _open();
    } else if ((old.pins != widget.pins || old.notes != widget.notes) &&
        _ready) {
      _viewer.invalidate();
    }
  }

  @override
  void dispose() {
    _flush();
    _settle?.cancel();
    _search.removeListener(_searched);
    _search.dispose();
    if (widget.controller._view == this) widget.controller._view = null;
    super.dispose();
  }

  void _attach() => widget.controller._view = this;

  void _open() {
    _page = widget.initialPage;
    _missing = !File(widget.path).existsSync();
    if (_missing) _report(PdfOpenProblem.missing);
  }

  void _report(PdfOpenProblem problem) {
    if (_reported) return;
    _reported = true;
    // Called from build; the caller may well rebuild in answer.
    _afterFrame(() => widget.onProblem?.call(problem));
  }

  /// Runs [then] once a frame is done, asking for one: the screen may be still.
  void _afterFrame(VoidCallback then) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) then();
      })
      ..ensureVisualUpdate();
  }

  /// Tells listeners, once the frame being built is done.
  void _changed() {
    if (WidgetsBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      widget.controller._changed();
    } else {
      _afterFrame(() => widget.controller._changed());
    }
  }

  // ------------------------------------------------------------ position

  void _moved() {
    if (!_ready) return;
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 600), () {
      _tell();
      _changed();
    });
  }

  /// Says now what is still waiting to be said.
  void _flush() {
    if (!(_settle?.isActive ?? false)) return;
    _settle?.cancel();
    _tell();
  }

  void _tell() {
    if (!_ready || !_viewer.isReady) return;
    final now = (_page, _viewer.pageCount, _viewer.currentZoom);
    if (now == _told) return;
    _told = now;
    final tell = widget.onPosition;
    if (tell != null) scheduleMicrotask(() => tell(now.$1, now.$2, now.$3));
  }

  // ------------------------------------------------------------ opening

  Future<void> _onReady(
    PdfDocument document,
    PdfViewerController viewer,
  ) async {
    _ready = true;
    _page = viewer.pageNumber ?? _page;
    viewer.addListener(_moved);
    final zoom = widget.initialZoom;
    if (zoom != null && zoom.isFinite && zoom > 0) {
      await viewer.setZoom(
        viewer.centerPosition,
        zoom.clamp(viewer.minScale, viewer.maxScale),
        duration: Duration.zero,
      );
    }
    if (!mounted || viewer != _viewer) return;
    _changed();
    _moved();
    final outline = <OutlineEntry>[];
    void walk(List<PdfOutlineNode> nodes, int depth) {
      for (final node in nodes) {
        final page = node.dest?.pageNumber;
        if (page != null && outline.length < 200) {
          outline.add(OutlineEntry(title: node.title, page: page));
        }
        if (depth < 8) walk(node.children, depth + 1);
      }
    }

    walk(await document.loadOutline(), 0);
    if (!mounted || viewer != _viewer) return;
    _outline = outline;
    _changed();
  }

  // ------------------------------------------------------------ moving

  Future<void> _goToPage(int page) async {
    if (!_ready) return;
    final to = page.clamp(1, _viewer.pageCount);
    await _viewer.goToPage(pageNumber: to);
    _page = to;
    _changed();
    _moved();
  }

  Future<void> _scrollBy(double viewports) async {
    if (!_ready) return;
    final centre =
        _viewer.centerPosition +
        Offset(0, _viewer.visibleRect.height * viewports);
    await _viewer.goTo(
      _viewer.makeMatrixInSafeRange(
        _viewer.calcMatrixFor(centre),
        forceClamp: true,
      ),
    );
  }

  Future<void> _reveal(int page, List<PageRect> rects) async {
    if (!_ready || rects.isEmpty) return;
    final layouts = _viewer.layout.pageLayouts;
    if (page < 1 || page > layouts.length) return;
    final over = rects
        .map((r) => _inPage(r, layouts[page - 1]))
        .reduce((a, b) => a.expandToInclude(b));
    final seen = _viewer.visibleRect;
    if (over.top >= seen.top && over.bottom <= seen.top + seen.height * .35) {
      return;
    }
    await _viewer.goTo(
      _viewer.makeMatrixInSafeRange(
        _viewer.calcMatrixFor(
          Offset(
            _viewer.centerPosition.dx,
            over.top + seen.height * (.5 - .08),
          ),
        ),
        forceClamp: true,
      ),
    );
  }

  Future<void> _zoom({required bool up}) async {
    if (!_ready) return;
    await (up ? _viewer.zoomUp() : _viewer.zoomDown());
    _changed();
  }

  Future<void> _fitWidth() async {
    if (!_ready) return;
    // The document's width fits the view, not the page's: on a wide view the
    // pages stop at their widest.
    final zoom = _viewer.viewSize.width / _viewer.layout.documentSize.width;
    await _viewer.goTo(
      _viewer.makeMatrixInSafeRange(
        _viewer.calcMatrixFor(
          Offset(
            _viewer.layout.documentSize.width / 2,
            _viewer.centerPosition.dy,
          ),
          zoom: zoom,
        ),
        forceClamp: true,
      ),
    );
    _changed();
  }

  void _setBack(int? page) {
    _backPage = page;
    _changed();
  }

  Future<void> _goBack() async {
    final page = _backPage;
    if (page == null) return;
    _setBack(null);
    await _goToPage(page);
  }

  void _followLink(PdfLink link) {
    final url = link.url;
    if (url != null) {
      widget.onExternalLink?.call(url);
    } else if (link.dest != null) {
      _setBack(_page);
      _viewer.goToDest(link.dest);
    }
  }

  // ------------------------------------------------------------ finding

  void _find(String query) {
    if (!_ready) return;
    if (query.trim().isEmpty) {
      _search.resetTextSearch();
    } else {
      _search.startTextSearch(
        findPattern(query),
        caseInsensitive: true,
        searchImmediately: true,
      );
    }
    _changed();
  }

  Future<void> _step(int by) async {
    final count = _search.matches.length;
    if (count == 0) return;
    final at = _search.currentIndex;
    final next = at == null ? (by > 0 ? 0 : count - 1) : (at + by) % count;
    await _search.goToMatchOfIndex(next);
  }

  void _searched() {
    if (_ready && _viewer.isReady) _viewer.invalidate();
    _changed();
  }

  // ------------------------------------------------------------ text

  Future<PageText?> _pageText(int page) async {
    if (!_ready || page < 1 || page > _viewer.pageCount) return null;
    final loaded = await _viewer.pages[page - 1].ensureLoaded();
    final text = await loaded.loadStructuredText();
    return PageText.fromRaw(page, text.fullText);
  }

  Future<List<TextBlock>> _pageBlocks(int number) async {
    if (!_ready || number < 1 || number > _viewer.pageCount) return const [];
    final page = await _viewer.pages[number - 1].ensureLoaded();
    final text = await page.loadStructuredText();
    final size = Size(page.width, page.height);
    final lines = <(StringBuffer, Rect)>[];
    for (final f in text.fragments) {
      final words = f.text.replaceAll(RegExp(r'\s+'), ' ');
      // The spaces of a line are often fragments of their own; without them
      // the words run together.
      if (words.trim().isEmpty) {
        lines.lastOrNull?.$1.write(' ');
        continue;
      }
      final box = f.bounds.toRect(page: page, scaledPageSize: size);
      final last = lines.lastOrNull;
      // One line goes on while the next piece stands beside it, not across
      // the gap between two columns.
      if (last != null &&
          (box.center.dy - last.$2.center.dy).abs() < last.$2.height / 2 &&
          box.left >= last.$2.left &&
          box.left - last.$2.right < last.$2.height * 1.5) {
        last.$1.write(words);
        lines.last = (last.$1, last.$2.expandToInclude(box));
      } else {
        lines.add((StringBuffer(words), box));
      }
    }
    return [
      for (final (words, box) in lines)
        TextBlock(
          text: quoteText(words.toString()),
          x: box.left / size.width,
          y: box.top / size.height,
          width: box.width / size.width,
          height: box.height / size.height,
        ),
    ];
  }

  Future<List<PageRect>> _locate(int number, String quote) async {
    if (!_ready || number < 1 || number > _viewer.pageCount) return const [];
    if (quote.trim().isEmpty) return const [];
    final page = await _viewer.pages[number - 1].ensureLoaded();
    final text = await page.loadStructuredText();
    final found = findPattern(quote).firstMatch(text.fullText);
    if (found == null) return const [];
    return _lineRects(page, [
      PdfPageTextRange(pageText: text, start: found.start, end: found.end),
    ]);
  }

  static List<PageRect> _lineRects(
    PdfPage page,
    Iterable<PdfPageTextRange> ranges,
  ) {
    final size = Size(page.width, page.height);
    final lines = _mergeLines([
      for (final range in ranges)
        for (final f in range.enumerateFragmentBoundingRects())
          f.bounds.toRect(page: page, scaledPageSize: size),
    ]);
    return [
      for (final line in lines)
        PageRect(
          left: line.left / size.width,
          top: line.top / size.height,
          width: line.width / size.width,
          height: line.height / size.height,
        ),
    ];
  }

  Future<bool> _isScanned() async {
    if (!_ready) return false;
    final viewer = _viewer;
    for (var page = 1; page <= viewer.pageCount; page++) {
      final text = await _pageText(page);
      if (!mounted || viewer != _viewer || text == null) return false;
      if (!text.isImage) return false;
    }
    return true;
  }

  // ------------------------------------------------------------ selection

  Future<void> _selected(PdfTextSelection selection) async {
    final asked = ++_selectionAsked;
    final ranges = selection.hasSelectedText
        ? await selection.getSelectedTextRanges()
        : const <PdfPageTextRange>[];
    if (!mounted || asked != _selectionAsked || !_viewer.isReady) return;
    PdfSelection? now;
    if (ranges.isNotEmpty) {
      // A passage is on one page; a longer drag keeps its first.
      final number = ranges.first.pageNumber;
      final here = ranges.where((r) => r.pageNumber == number);
      final text = quoteText(here.map((r) => r.text).join('\n'));
      if (text.isNotEmpty) {
        now = PdfSelection(
          number,
          text,
          _lineRects(_viewer.pages[number - 1], here),
        );
      }
    }
    if (now == null && _selection == null) return;
    setState(() => _selection = now);
    widget.onSelection?.call(now);
    _changed();
  }

  /// Joins the pieces of one line. Pieces far apart are in different columns.
  static List<Rect> _mergeLines(List<Rect> boxes) {
    final lines = <Rect>[];
    for (final box in boxes) {
      if (box.width <= 0 || box.height <= 0) continue;
      if (lines.isNotEmpty) {
        final last = lines.last;
        final overlap =
            math.min(last.bottom, box.bottom) - math.max(last.top, box.top);
        final gap =
            math.max(last.left, box.left) - math.min(last.right, box.right);
        if (overlap > math.min(last.height, box.height) / 2 &&
            gap < 2 * box.height) {
          lines.last = last.expandToInclude(box);
          continue;
        }
      }
      lines.add(box);
    }
    return lines;
  }

  Future<void> _clearSelection() async {
    if (_ready) await _viewer.textSelectionDelegate.clearTextSelection();
  }

  // ------------------------------------------------------------ taps

  static Rect _inPage(PageRect r, Rect page) => Rect.fromLTWH(
    page.left + r.left * page.width,
    page.top + r.top * page.height,
    r.width * page.width,
    r.height * page.height,
  );

  bool _onTap(
    BuildContext context,
    PdfViewerController viewer,
    PdfViewerGeneralTapHandlerDetails details,
  ) {
    final at = details.documentPosition;
    final layouts = viewer.layout.pageLayouts;
    final index = layouts.indexWhere((r) => r.contains(at));
    if (index < 0) return false;
    if (details.type == PdfViewerGeneralTapType.doubleTap) {
      unawaited(_zoomToColumn(index, at));
      return true;
    }
    if (details.type != PdfViewerGeneralTapType.tap) return false;
    for (final pin in widget.pins.where((p) => p.page == index + 1)) {
      if (pin.rects.any((r) => _inPage(r, layouts[index]).contains(at))) {
        widget.onPinTap?.call(pin);
        return true;
      }
    }
    for (final note in widget.notes.where((n) => n.page == index + 1)) {
      if (note.rects.any((r) => _inPage(r, layouts[index]).contains(at))) {
        widget.onNoteTap?.call(note.id);
        return true;
      }
    }
    return false;
  }

  /// Fits the column of text under [at] to the view; a second time fits the page again.
  Future<void> _zoomToColumn(int index, Offset at) async {
    final viewer = _viewer;
    final layout = viewer.layout.pageLayouts[index];
    final fit = viewer.viewSize.width / viewer.layout.documentSize.width;
    if (viewer.currentZoom > fit * 1.1) return _fitWidth();
    final page = await viewer.pages[index].ensureLoaded();
    final text = await page.loadStructuredText();
    if (!mounted || viewer != _viewer) return;
    final x = (at.dx - layout.left) / layout.width * page.width;
    Rect? column;
    final size = Size(page.width, page.height);
    for (final f in text.fragments) {
      final box = f.bounds.toRect(page: page, scaledPageSize: size);
      // A line as wide as the page is a title, not a column.
      if (box.left <= x && x <= box.right && box.width < size.width * 0.6) {
        column = column?.expandToInclude(box) ?? box;
      }
    }
    final scale = layout.width / page.width;
    final target = column == null
        ? Rect.fromCenter(center: at, width: layout.width / 2, height: 1)
        : Rect.fromLTWH(
            layout.left + column.left * scale - PdfView.gap,
            at.dy,
            column.width * scale + 2 * PdfView.gap,
            1,
          );
    await viewer.goTo(
      viewer.calcMatrixFor(
        Offset(target.center.dx, at.dy),
        zoom: (viewer.viewSize.width / target.width).clamp(
          viewer.minScale,
          viewer.maxScale,
        ),
      ),
    );
  }

  // ------------------------------------------------------------ drawing

  void _paintPage(Canvas canvas, Rect pageRect, PdfPage page) {
    final colors = context.colors;
    canvas.drawRect(
      pageRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = colors.rule,
    );
    // The tint darkens the paper and leaves the ink; on inverted pages the reverse.
    final tint = Paint()
      ..color = widget.invertPages
          ? const Color(0x66E0B15A)
          : const Color(0xFFF6E9D2)
      ..blendMode = widget.invertPages ? BlendMode.screen : BlendMode.multiply;
    final under = Paint()..color = const Color(0xFF8A5200);
    // What is being asked about is no pin: another tint and no line under it.
    final asking = Paint()
      ..color = widget.invertPages
          ? const Color(0x665A8FE0)
          : const Color(0xFFDCE8FA)
      ..blendMode = tint.blendMode;
    for (final pin in widget.pins.where((p) => p.page == page.pageNumber)) {
      for (final rect in pin.rects) {
        final box = _inPage(rect, pageRect);
        if (pin.pinId == attachedPin) {
          canvas.drawRect(box, asking);
          continue;
        }
        canvas.drawRect(box, tint);
        // Below the box, clear of the letters that hang.
        canvas.drawRect(
          Rect.fromLTWH(box.left, box.bottom + 1, box.width, 2),
          under,
        );
      }
    }
    // A note's line is broken, to be told from a pin's without its colour.
    final dash = Paint()..color = const Color(0xFF1F6F5B);
    for (final note in widget.notes.where((n) => n.page == page.pageNumber)) {
      for (final rect in note.rects) {
        final box = _inPage(rect, pageRect);
        for (var x = box.left; x < box.right; x += 7) {
          canvas.drawRect(
            // Close under a small page's words, lower under a large one's.
            Rect.fromLTWH(
              x,
              box.bottom + math.min(4, box.height * .2),
              math.min(4, box.right - x),
              2,
            ),
            dash,
          );
        }
      }
    }
  }

  /// Find's matches, a line at a time: the viewer's own painter fills the one box
  /// around a match, which for a word broken over two lines is both lines whole.
  void _paintMatches(Canvas canvas, Rect pageRect, PdfPage page) {
    for (final (i, match) in _search.matches.indexed) {
      if (match.pageNumber != page.pageNumber) continue;
      final paint = Paint()
        ..color = i == _search.currentIndex
            ? const Color(0xFFFFC266)
            : const Color(0xFFFFF29A)
        ..blendMode = BlendMode.multiply;
      for (final rect in _lineRects(page, [match])) {
        canvas.drawRect(_inPage(rect, pageRect), paint);
      }
    }
  }

  Widget _actions(BuildContext context) {
    final selection = _selection;
    final build = widget.selectionActions;
    if (selection == null || build == null || !_viewer.isReady) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<Matrix4>(
      valueListenable: _viewer,
      builder: (context, _, _) {
        final layouts = _viewer.layout.pageLayouts;
        if (selection.rects.isEmpty || selection.page > layouts.length) {
          return const SizedBox.shrink();
        }
        final page = layouts[selection.page - 1];
        final over = selection.rects
            .map((r) => _inPage(r, page))
            .reduce((a, b) => a.expandToInclude(b));
        return CustomSingleChildLayout(
          delegate: _Beside(
            Rect.fromPoints(
              _viewer.documentToLocal(over.topLeft),
              _viewer.documentToLocal(over.bottomRight),
            ),
          ),
          child: build(context, selection),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (_missing) return ColoredBox(color: colors.sunken);
    return ColoredBox(
      color: colors.sunken,
      child: Stack(
        children: [
          Positioned.fill(
            child: PdfViewer.file(
              widget.path,
              key: ValueKey(widget.path),
              controller: _viewer,
              initialPageNumber: widget.initialPage,
              params: _params(colors.sunken),
            ),
          ),
          Positioned.fill(child: Builder(builder: _actions)),
        ],
      ),
    );
  }

  PdfViewerParams _params(Color ground) => PdfViewerParams(
    backgroundColor: ground,
    pageDropShadow: null,
    darkMode: widget.invertPages ? const PdfDarkModeSettings() : null,
    layoutStrategy: const _CappedLayout(),
    sizeDelegateProvider: const PdfViewerSizeDelegateProviderSmart(),
    enableKeyboardNavigation: false,
    pagePaintCallbacks: [_paintPage, _paintMatches],
    onViewerReady: _onReady,
    onPageChanged: (page) {
      if (page == null || page == _page) return;
      _page = page;
      _changed();
      _moved();
    },
    onGeneralTap: _onTap,
    // Links are ours: the viewer's targets have no name for a screen reader,
    // and fail when the file closes before they have loaded.
    pageOverlaysBuilder: (context, pageRect, page) => [
      _PageLinks(page: page, size: pageRect.size, follow: _followLink),
      ..._pinTargets(context, pageRect, page),
      ..._noteSigns(context, pageRect, page),
    ],
    textSelectionParams: PdfTextSelectionParams(
      onTextSelectionChange: _selected,
      // The caller's actions take the place of the viewer's own menu.
      showContextMenuAutomatically: widget.selectionActions == null
          ? null
          : false,
    ),
    errorBannerBuilder: (context, error, stack, ref) {
      _report(
        error is PdfPasswordException
            ? PdfOpenProblem.passwordProtected
            : PdfOpenProblem.damaged,
      );
      return const SizedBox.shrink();
    },
    loadingBannerBuilder: (context, read, total) =>
        _Loading(read: read, total: total),
  );

  /// The sign in the margin beside each note; a tap opens it.
  List<Widget> _noteSigns(BuildContext context, Rect pageRect, PdfPage page) {
    const size = 24.0;
    final signs = <Widget>[];
    var unplaced = 0;
    final taken = <double>[];
    for (final note in widget.notes.where((n) => n.page == page.pageNumber)) {
      // A note on the page as a whole stands at its top.
      var top = note.rects.isEmpty
          ? 4.0 + size * unplaced++
          : math.max(
              0.0,
              (note.rects.first.top + note.rects.first.height / 2) *
                      pageRect.height -
                  size / 2,
            );
      while (taken.any((t) => (t - top).abs() < size)) {
        top += size;
      }
      taken.add(top);
      signs.add(
        Positioned(
          left: 2,
          top: top,
          width: size,
          height: size,
          child: Semantics(
            button: true,
            label: 'Note on page ${page.pageNumber}',
            onTap: () => widget.onNoteTap?.call(note.id),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                key: ValueKey('note sign ${note.id}'),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () => widget.onNoteTap?.call(note.id),
                // The page is white in both themes.
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xFFFFFFFF),
                    borderRadius: BorderRadius.all(Radius.circular(4)),
                  ),
                  child: Icon(
                    Icons.sticky_note_2_outlined,
                    size: 20,
                    color: Color(0xFF1F6F5B),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return signs;
  }

  /// Pinned passages for a screen reader. Taps are left to [_onTap].
  List<Widget> _pinTargets(BuildContext context, Rect pageRect, PdfPage page) =>
      [
        for (final pin in widget.pins.where((p) => p.page == page.pageNumber))
          if (pin.rects.isNotEmpty)
            Positioned.fromRect(
              rect: _inPage(pin.rects.first, Offset.zero & pageRect.size),
              child: Semantics(
                label: 'pinned passage',
                value: pin.quote,
                customSemanticsActions: {
                  const CustomSemanticsAction(label: 'Open pin'): () =>
                      widget.onPinTap?.call(pin),
                },
                child: const SizedBox.expand(),
              ),
            ),
      ];
}

/// Pages stacked down the view, each as wide as it but no wider than
/// [PdfView.maxPageWidth]; zooming in takes the whole view.
class _CappedLayout extends PdfPageLayoutStrategy {
  const _CappedLayout();

  static const _column = SequentialPagesLayout(
    margin: PdfView.gap,
    spacing: PdfView.gap,
    fitMode: PdfFitMode.fill,
  );

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) {
    const widest = PdfView.maxPageWidth + 2 * PdfView.gap;
    final view = context.viewport;
    if (view.width <= widest) return _column.resolve(context);
    final column = _column.resolve(
      PdfPageLayoutContext(
        pages: context.pages,
        viewport: Size(widest, view.height),
        boundaryMargin: context.boundaryMargin,
        paged: context.paged,
      ),
    );
    final aside = (view.width - column.documentSize.width) / 2;
    return PdfPageLayout(
      pageLayouts: [
        for (final r in column.pageLayouts) r.shift(Offset(aside, 0)),
      ],
      documentSize: Size(view.width, column.documentSize.height),
      margin: column.margin,
      fitMode: column.fitMode,
      primaryAxis: column.primaryAxis,
    );
  }

  @override
  bool operator ==(Object other) => other is _CappedLayout;

  @override
  int get hashCode => (_CappedLayout).hashCode;
}

/// The links of one page.
class _PageLinks extends StatefulWidget {
  const _PageLinks({
    required this.page,
    required this.size,
    required this.follow,
  });

  final PdfPage page;

  /// The page as it is drawn.
  final Size size;
  final ValueChanged<PdfLink> follow;

  @override
  State<_PageLinks> createState() => _PageLinksState();
}

class _PageLinksState extends State<_PageLinks> {
  List<PdfLink> _links = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_PageLinks old) {
    super.didUpdateWidget(old);
    if (old.page != widget.page) _load();
  }

  Future<void> _load() async {
    final page = widget.page;
    try {
      final links = await page.loadLinks(enableAutoLinkDetection: true);
      if (mounted && page == widget.page) setState(() => _links = links);
    } on StateError {
      // The file closed while they were being read.
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      for (final link in _links)
        for (final rect in link.rects)
          Positioned.fromRect(
            rect: rect.toRect(page: widget.page, scaledPageSize: widget.size),
            child: _target(link),
          ),
    ],
  );

  Widget _target(PdfLink link) {
    final url = link.url;
    return Semantics(
      link: true,
      linkUrl: url,
      label: url != null
          ? 'Link to ${url.host.isEmpty ? url : url.host}'
          : 'Link to page ${link.dest?.pageNumber ?? '?'}',
      onTap: () => widget.follow(link),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: () => widget.follow(link),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

/// A bar, if the file takes longer than a moment to open (UX §7.9.6).
class _Loading extends StatefulWidget {
  const _Loading({required this.read, required this.total});

  final int read;
  final int? total;

  @override
  State<_Loading> createState() => _LoadingState();
}

class _LoadingState extends State<_Loading> {
  Timer? _wait;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _wait = Timer(const Duration(milliseconds: 300), () {
      setState(() => _show = true);
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    final total = widget.total ?? 0;
    return Center(
      child: SizedBox(
        width: 240,
        child: LinearProgressIndicator(
          value: total > 0
              ? widget.read / total
              : (MediaQuery.disableAnimationsOf(context) ? 0 : null),
          semanticsLabel: 'Opening the paper',
        ),
      ),
    );
  }
}

/// Above [target] when there is room, else below it, and inside the view.
class _Beside extends SingleChildLayoutDelegate {
  _Beside(this.target);

  /// Room between the actions and the passage, clear of the selection handles.
  static const space = 12.0;

  final Rect target;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    final x = (target.center.dx - child.width / 2).clamp(
      0.0,
      math.max(0.0, size.width - child.width),
    );
    final above = target.top - space - child.height;
    final below = target.bottom + 2 * space;
    final y = above >= 0
        ? above
        : below.clamp(0.0, math.max(0.0, size.height - child.height));
    return Offset(x.toDouble(), y.toDouble());
  }

  @override
  bool shouldRelayout(_Beside old) => old.target != target;
}
