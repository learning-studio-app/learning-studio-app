// Your topics, a topic page and its editor (R30, 9d, UX §7.10.3 and §7.10.4).
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/knowledge/topics_screen.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';

const _jacobian = 'math.jacobian';

final _evidence = Evidence(
  eventId: 'E-1',
  at: '2026-11-20T10:00:00Z',
  kind: EvidenceKind.values.first,
  courseId: 'llm',
  lectureId: 'L03',
  lectureTitle: 'Gradients',
  text: 'What shape is the Jacobian of a map from R3 to R2?',
  correct: false,
  confidence: Confidence.high,
);

const _mixedUp = 'Mixed up rows and columns of the Jacobian twice when sure.';

final _page = TopicPage(
  topicId: _jacobian,
  title: 'Jacobian matrix',
  areaTitle: 'Calculus',
  courses: ['LLM Research Engineer', 'Calculus I'],
  labels: [
    PageLabel(key: 'also called', values: ['derivative matrix']),
  ],
  status: ConceptStatus.developing,
  stateWords: 'not used for a while',
  mixUp: false,
  lastUsed: '20 Nov',
  expectedText: 'refresher around now',
  whySummary: '4 answers · 3 right without help · wrong once when sure',
  why: [
    BeliefReason(text: 'You were wrong once when sure.', evidence: [_evidence]),
  ],
  blocks: [
    PageBlock(kind: PageBlockKind.markdown, markdown: "## What I've seen"),
    PageBlock(
      kind: PageBlockKind.teacher,
      markdown: '',
      sentence: PageSentence(
        section: "What I've seen",
        text: _mixedUp,
        number: 1,
        evidence: [_evidence],
      ),
    ),
    PageBlock(
      kind: PageBlockKind.markdown,
      markdown: '## My notes\n\nRows are outputs, columns are inputs.',
    ),
  ],
  myNotes: [
    NoteView(
      noteId: 'N-1',
      lectureId: 'L01',
      segmentId: 'L01.S09',
      title: 'Note on L01 step 9',
      bodyMd: 'x',
      updatedAt: '2026-11-20T10:00:00Z',
    ),
  ],
  text:
      '---\nid: math.jacobian\n---\n## My notes\n\nRows are outputs, '
      'columns are inputs.\n',
);

const _aboutMe = TopicPage(
  topicId: 'about-me',
  title: 'About me',
  areaTitle: '',
  courses: [],
  labels: [],
  stateWords: '',
  mixUp: false,
  whySummary: '',
  why: [],
  blocks: [],
  myNotes: [],
  text: '---\nid: about-me\n---\n',
);

OverviewTopic _topic(
  String id,
  String name,
  String state, {
  bool mix = false,
}) => OverviewTopic(
  topicId: id,
  name: name,
  status: ConceptStatus.proficient,
  stateWords: state,
  mixUp: mix,
  correctedToday: false,
  lastUsed: '3 days ago',
  courses: const [],
);

FakeStudio _studio() => FakeStudio()
  ..overview = KnowledgeOverview(
    paused: false,
    aboutMe: "I'm a physicist; linear algebra is home ground.",
    refreshers: 5,
    nextRefresher: 'Jacobian matrix',
    subjects: [
      OverviewSubject(
        areaId: 'math',
        title: 'Calculus',
        declared: FluencyLevel.uses,
        shown: FluencyLevel.uses,
        shownReason: 'Deep needs answers across more topics: 2 of 4.',
        topics: [
          _topic('math.chain', 'Chain rule', 'solid'),
          _topic(_jacobian, 'Jacobian matrix', 'not used for a while'),
        ],
      ),
      OverviewSubject(
        areaId: 'nn',
        title: 'Transformers',
        declared: FluencyLevel.unsaid,
        shown: FluencyLevel.unsaid,
        topics: [
          _topic(
            'nn.temperature',
            'Softmax temperature',
            'has gone wrong lately',
            mix: true,
          ),
        ],
      ),
    ],
    notStarted: const [NotStartedTopic(topicId: 'x.kl', name: 'KL divergence')],
  )
  ..topicPages[_jacobian] = _page
  ..topicPages['about-me'] = _aboutMe;

Future<Harness> _list(
  WidgetTester tester, {
  Size size = phone,
  FakeStudio? studio,
  double textScale = 1,
}) async {
  final h = await pumpApp(
    tester,
    size: size,
    studio: studio ?? _studio(),
    textScale: textScale,
  );
  await h.tap('Your topics');
  expect(find.byType(TopicsScreen), findsOneWidget);
  return h;
}

void main() {
  testWidgets('the list: subjects, states and what is not started', (
    tester,
  ) async {
    final h = await _list(tester);
    expect(find.text('CALCULUS'), findsOneWidget);
    expect(find.text('You said: I use it'), findsOneWidget);
    expect(find.text('Shown so far: uses it well'), findsOneWidget);
    expect(find.text('Not said'), findsOneWidget);
    expect(find.text('Not enough answers yet'), findsOneWidget);
    expect(find.text('Refreshers · 5'), findsOneWidget);
    expect(
      find.text('has gone wrong lately · has caught you more than once'),
      findsOneWidget,
    );
    expect(find.text('KL divergence'), findsNothing);
    await h.tap('Not started · 1');
    expect(find.text('KL divergence'), findsOneWidget);
    await h.tap('Shown so far: uses it well');
    expect(find.textContaining('2 of 4'), findsOneWidget);
  });

  testWidgets('a subject can be declared', (tester) async {
    final h = await _list(tester);
    await h.tap('Not said');
    await tester.tap(find.text('I could teach it'));
    await h.settle();
    expect(h.studio.knowledgeCalls, contains(startsWith('declareFluency nn')));
  });

  testWidgets('a topic page: why, evidence and notes', (tester) async {
    final h = await _list(tester);
    await h.tap('Jacobian matrix');
    expect(
      find.textContaining('also called: derivative matrix'),
      findsOneWidget,
    );
    expect(
      find.textContaining('expected to need a refresher around now'),
      findsOneWidget,
    );
    expect(find.textContaining('What shape is'), findsNothing);
    await h.tap(
      'Why I think so · 4 answers · 3 right without help · wrong once when sure',
    );
    expect(find.textContaining('What shape is'), findsOneWidget);
    expect(
      find.bySemanticsLabel("Teacher's note, $_mixedUp, evidence: 1 answer"),
      findsOneWidget,
    );
    await tester.tap(find.textContaining('Mixed up rows', findRichText: true));
    await h.settle();
    expect(find.textContaining('What shape is'), findsNWidgets(2));
    expect(find.textContaining('marked high confidence'), findsNWidgets(2));
  });

  testWidgets('removing a sentence can be undone, then it is removed', (
    tester,
  ) async {
    final h = await _list(tester);
    await h.tap('Jacobian matrix');
    Future<void> remove() async {
      await tester.tap(find.bySemanticsLabel('More for this sentence'));
      await h.settle();
      await h.tap('Remove');
    }

    final sentence = find.textContaining('Mixed up rows', findRichText: true);
    await remove();
    expect(sentence, findsNothing);
    await h.tap('Undo');
    expect(sentence, findsOneWidget);
    await remove();
    await tester.pump(const Duration(seconds: 6));
    await h.settle();
    expect(
      h.studio.knowledgeCalls,
      contains('removePageSentence $_jacobian $_mixedUp'),
    );
  });

  testWidgets('erasing a topic asks, then leaves the page', (tester) async {
    final h = await _list(tester);
    await h.tap('Jacobian matrix');
    await tester.tap(find.bySemanticsLabel('More for Jacobian matrix'));
    await h.settle();
    await h.tap('Erase this topic…');
    expect(find.textContaining('in Git'), findsOneWidget);
    await h.tap('Erase');
    expect(h.studio.knowledgeCalls, contains('eraseTopic $_jacobian'));
    expect(find.text('CALCULUS'), findsOneWidget);
    expect(find.bySemanticsLabel('More for Jacobian matrix'), findsNothing);
  });

  testWidgets('editing: preview, discard and Done', (tester) async {
    final h = await _list(tester);
    await h.tap('Jacobian matrix');
    await h.tap('Edit');
    expect(find.textContaining('it becomes yours'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '${_page.text}More.\n');
    await h.settle();
    await h.tap('Preview');
    expect(find.textContaining('More.', findRichText: true), findsWidgets);
    expect(find.textContaining('id: math', findRichText: true), findsNothing);
    await h.tapLabel('Back');
    expect(find.text('Discard what you wrote?'), findsOneWidget);
    await h.tap('Keep writing');
    await h.tap('Done');
    expect(
      h.studio.knowledgeCalls,
      contains('saveTopicPage $_jacobian ${_page.text}More.\n'),
    );
    expect(find.textContaining('it becomes yours'), findsNothing);
  });

  testWidgets('About you prompts when it is empty', (tester) async {
    final h = await _list(tester);
    await h.tap('About you');
    expect(find.textContaining('Tell me anything'), findsOneWidget);
    await h.tap('Write');
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('search groups what it finds', (tester) async {
    final studio = _studio()
      ..searchHits = const [
        SearchHit(
          kind: SearchKind.topic,
          title: 'Jacobian matrix',
          snippet: 'derivative matrix',
          topicId: _jacobian,
        ),
        SearchHit(
          kind: SearchKind.question,
          title: 'Why rows?',
          snippet: '',
          lectureId: 'L01',
          stepId: 'L01.S02',
        ),
      ];
    final h = await _list(tester, studio: studio);
    await h.tapLabel('Search');
    await tester.enterText(find.byType(TextField), 'jac');
    await h.settle();
    expect(find.text('Topics'), findsOneWidget);
    expect(find.text('Questions'), findsOneWidget);
    expect(find.text('Notes'), findsNothing);
    expect(find.text('CALCULUS'), findsNothing);
  });

  testWidgets('Pause says so', (tester) async {
    final h = await _list(tester);
    h.studio.overview = const KnowledgeOverview(
      paused: true,
      refreshers: 0,
      subjects: [],
      notStarted: [],
    );
    await tester.tap(find.byType(Switch));
    await h.settle();
    expect(h.studio.knowledgeCalls, contains('setPaused true'));
    expect(find.textContaining('Paused.'), findsOneWidget);
    expect(find.textContaining("I don't know anything"), findsOneWidget);
    expect(find.text('Tell me what you already know'), findsOneWidget);
  });

  testWidgets('on a laptop the page is beside the list', (tester) async {
    final h = await _list(tester, size: laptop);
    await h.tap('Jacobian matrix');
    expect(find.text('CALCULUS'), findsOneWidget);
    expect(find.textContaining('also called'), findsOneWidget);
    await h.tap('Edit');
    await tester.enterText(find.byType(TextField).last, 'New words.');
    await h.settle();
    // Editor and preview together.
    expect(find.text('Preview'), findsNothing);
    expect(find.textContaining('New words.'), findsNWidgets(2));
    await h.tap('Chain rule');
    expect(find.text('Discard what you wrote?'), findsOneWidget);
    await h.tap('Discard');
    expect(find.textContaining('it becomes yours'), findsNothing);
  });

  testWidgets('targets are 48 high and large text fits', (tester) async {
    final h = await _list(tester, textScale: 2);
    await h.tap('Jacobian matrix');
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.bySemanticsLabel('More for this sentence')).height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('Open topic from the backlog and from Why this?', (tester) async {
    const card = RefresherCard(
      refresherId: 'R-1',
      topicId: _jacobian,
      title: 'Jacobian matrix',
      minutes: 3,
      note: '',
      group: RefresherGroup.beforeNext,
    );
    final studio = _studio()
      ..todayFacts = const TodayKnowledge(
        line: BeliefLine(
          id: LineId.a1,
          text: 'Welcome back.',
          conceptId: _jacobian,
        ),
        refresherFilled: false,
        waiting: 1,
      )
      ..backlog = const RefresherBacklog(waiting: [card], doneLately: [])
      ..beliefs = [
        const TopicBelief(
          topicId: _jacobian,
          name: 'Jacobian matrix',
          areaId: 'math',
          areaTitle: 'Calculus',
          state: TopicStanding.fading,
          weak: false,
          mixUp: false,
          declared: FluencyLevel.unsaid,
          shown: FluencyLevel.unsaid,
          reasons: [],
        ),
      ];
    final h = await pumpApp(tester, studio: studio);
    await h.tap('Refreshers · 1');
    await tester.tap(find.bySemanticsLabel('More for Jacobian matrix'));
    await h.settle();
    await tester.tap(find.text('Open topic'));
    await h.settle();
    expect(find.textContaining('also called'), findsOneWidget);
    await h.tapLabel('Back');
    await h.tapLabel('Back');
    await h.tap('Why this?');
    await h.tap('Open topic');
    // Opened at its reasons.
    expect(find.textContaining('What shape is'), findsOneWidget);
  });

  testWidgets('Settings leads to Your topics on a phone', (tester) async {
    final h = await pumpApp(tester, studio: _studio());
    await h.tapLabel('Settings');
    await h.tap('Your topics');
    expect(find.byType(TopicsScreen), findsOneWidget);
  });

  testWidgets('a note with its place lost, and highlights', (tester) async {
    const note = NoteView(
      noteId: 'N-9',
      lectureId: 'L01',
      title: 'Lost one',
      bodyMd: 'Keep me.',
      updatedAt: '2026-11-20T10:00:00Z',
      placeLost: true,
    );
    final studio = _studio()
      ..noteList.add(note)
      ..topicPages[_jacobian] = const TopicPage(
        topicId: _jacobian,
        title: 'Jacobian matrix',
        areaTitle: 'Calculus',
        courses: [],
        labels: [],
        stateWords: 'solid',
        mixUp: false,
        whySummary: '',
        why: [],
        blocks: [],
        myNotes: [
          note,
          NoteView(
            noteId: 'N-8',
            lectureId: 'L01',
            title: '',
            bodyMd: '\n## Rows first\nThen columns.',
            updatedAt: '2026-11-20T10:00:00Z',
            placeLost: false,
          ),
        ],
        highlights: [
          TopicHighlight(
            paperId: 'p1',
            paperTitle: 'Attention Is All You Need',
            page: 4,
            quote: 'scaled dot-product',
          ),
        ],
        text: '',
      );
    final h = await _list(tester, studio: studio);
    await h.tap('Jacobian matrix');
    expect(
      find.text('› Highlight in "Attention Is All You Need", p. 4'),
      findsOneWidget,
    );
    // Without a title, a note goes by how its text begins.
    expect(find.text('› Rows first · 20 Nov 2026'), findsOneWidget);
    await h.tap('› Lost one · 20 Nov 2026 · Place not found');
    expect(h.app.route.screen, Screen.lecture);
    await tester.ensureVisible(find.text('Place not found'));
    await h.settle();
    await tester.tap(find.bySemanticsLabel('Edit note Lost one'));
    await h.settle();
    await tester.enterText(find.byType(TextField).last, 'Changed.');
    await h.tap('Save');
    expect(h.studio.noteList.single.bodyMd, 'Changed.');
  });
}
