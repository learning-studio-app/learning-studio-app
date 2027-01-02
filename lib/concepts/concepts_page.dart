import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../app/shell.dart';
import '../src/rust/api/types.dart';
import '../study/step_view.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/loader.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/marks.dart';
import '../widgets/markdown/maths.dart';
import 'neighbour_diagram.dart';

class ConceptsPage extends StatelessWidget {
  const ConceptsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final id = app.seriesId!;
    final selected = app.route.screen == Screen.concept ? app.route.id : null;
    final list = Loader<List<ConceptRow>>(
      id: id,
      version: app.version,
      load: () => app.studio.concepts(seriesId: id),
      builder: (context, rows) => _ConceptList(rows: rows, selected: selected),
    );
    if (context.layout.compact) {
      return selected == null ? list : _Detail(conceptId: selected);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: context.layout.medium ? 280 : 320,
          decoration: BoxDecoration(
            border: Border(right: BorderSide(color: context.colors.rule)),
          ),
          child: list,
        ),
        Expanded(
          child: selected == null
              ? Center(
                  child: Text('Choose a concept.', style: context.text.label),
                )
              : _Detail(conceptId: selected),
        ),
      ],
    );
  }
}

bool matchesConcept(ConceptRow row, String query) {
  final q = query.toLowerCase();
  return q.isEmpty ||
      row.title.toLowerCase().contains(q) ||
      row.keywords.any((k) => k.toLowerCase().contains(q));
}

class _ConceptList extends StatefulWidget {
  const _ConceptList({required this.rows, required this.selected});
  final List<ConceptRow> rows;
  final String? selected;

  @override
  State<_ConceptList> createState() => _ConceptListState();
}

class _ConceptListState extends State<_ConceptList> {
  late final AppController app = AppScope.of(context);
  late final _search = TextEditingController(
    text: app.conceptQueries[app.seriesId!] ?? '',
  );
  final _focus = FocusNode(debugLabel: 'concept search');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    app.conceptSearch = _focus;
  }

  @override
  void dispose() {
    if (app.conceptSearch == _focus) app.conceptSearch = null;
    _focus.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim();
    final matches = [
      for (final r in widget.rows)
        if (matchesConcept(r, query)) r,
    ];
    final children = <Widget>[];
    int? tier;
    for (final row in matches) {
      if (row.tier != tier) {
        tier = row.tier;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
            child: Semantics(
              header: true,
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: Ladder(filled: tier, total: 5, label: 'Tier $tier'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Tier $tier · ${row.tierName}',
                      style: weighted(context.text.label, FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      children
        ..add(const Rule())
        ..add(
          Tappable(
            onTap: () => app.push(Screen.concept, row.conceptId),
            selected: row.conceptId == widget.selected,
            minHeight: 56,
            background: row.conceptId == widget.selected
                ? context.colors.accentTint
                : null,
            label:
                '${row.title}, ${conceptStatusWord(row.status)}'
                '${row.openGapSeverity == null ? '' : ', ${severityWord(row.openGapSeverity!)}'}'
                '${row.taughtIn == null ? '' : ', taught in ${row.taughtIn}'}',
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 24,
                    alignment: Alignment.centerLeft,
                    child: row.openGapSeverity != null
                        ? SeverityMark(row.openGapSeverity!)
                        : Ladder.mastery(row.status),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      plainLabel(context, row.title),
                      style: context.text.label,
                    ),
                  ),
                  if (row.taughtIn != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(row.taughtIn!, style: context.text.meta),
                    ),
                ],
              ),
            ),
          ),
        );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _search,
            focusNode: _focus,
            style: context.text.label,
            decoration: const InputDecoration(
              hintText: 'Search concepts',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) =>
                setState(() => app.conceptQueries[app.seriesId!] = v),
          ),
        ),
        Expanded(
          child: matches.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'No concept matches "$query"',
                    style: context.text.label,
                  ),
                )
              : ListView.builder(
                  key: const PageStorageKey('concepts'),
                  itemCount: children.length,
                  itemBuilder: (context, i) => children[i],
                ),
        ),
      ],
    );
  }
}

class _Detail extends StatefulWidget {
  const _Detail({required this.conceptId});
  final String conceptId;

  @override
  State<_Detail> createState() => _DetailState();
}

class _DetailState extends State<_Detail> {
  final _lists = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final id = app.seriesId!;
    return Column(
      children: [
        if (context.layout.compact || app.canBack)
          const PageBar(title: 'Concept'),
        Expanded(
          child: Loader<ConceptDetail>(
            id: '$id/${widget.conceptId}',
            version: app.version,
            load: () => app.studio.conceptDetail(
              seriesId: id,
              conceptId: widget.conceptId,
            ),
            builder: (context, detail) => _body(context, app, detail),
          ),
        ),
      ],
    );
  }

  Widget _body(BuildContext context, AppController app, ConceptDetail d) {
    final row = d.row;
    final c = context.colors;
    final status = row.openGapSeverity != null
        ? 'Open gap · ${row.openGapSeverity!.name}'
        : row.evidenceCount == 0
        ? 'No observations yet'
        : '${row.evidenceCount} '
              '${row.evidenceCount == 1 ? 'observation' : 'observations'} · '
              '${conceptStatusWord(row.status).toLowerCase()}';
    void open(String concept) => app.push(Screen.concept, concept);
    Widget links(String title, List<ConceptRow> rows) => rows.isEmpty
        ? const SizedBox.shrink()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionTitle(title, top: 24),
              for (final r in rows)
                LinkText(r.title, onTap: () => open(r.conceptId)),
            ],
          );
    return SingleChildScrollView(
      key: ValueKey(row.conceptId),
      padding: EdgeInsets.all(context.layout.margin)
          .add(EdgeInsets.only(bottom: context.bottomInset)),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  plainLabel(context, row.title),
                  style: context.text.stepTitle,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Tier ${row.tier} · ${row.tierName}',
                style: context.text.small,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (row.openGapSeverity != null)
                    SeverityMark(row.openGapSeverity!)
                  else
                    Ladder.mastery(row.status),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status,
                      style: context.text.label.copyWith(color: c.ink2),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              MarkdownView(d.summaryMd),
              const SizedBox(height: 24),
              NeighbourDiagram(
                detail: d,
                horizontal: context.layout.expanded,
                onOpen: open,
                onMore: () => Scrollable.ensureVisible(
                  _lists.currentContext!,
                  duration: context.layout.motion(200),
                ),
              ),
              if (row.taughtIn != null) ...[
                const SectionTitle('Taught in', top: 24),
                Align(
                  alignment: Alignment.centerLeft,
                  child: LinkText(
                    row.taughtIn!,
                    onTap: () => app.push(Screen.lecture, row.taughtIn),
                  ),
                ),
              ],
              KeyedSubtree(
                key: _lists,
                child: links('Builds on', d.prerequisites),
              ),
              links('Leads to', d.dependents),
              if (d.resources.isNotEmpty) ...[
                const SectionTitle('Resources', top: 24),
                ResourceList(d.resources),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
