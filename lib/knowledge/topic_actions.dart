/// Correcting and erasing what the teacher knows (R30.12, UX §7.10.8), and
/// **Pause** (R30.U10). Every function is true when something changed; the app
/// has re-read by then, so a screen only has to close or rebuild.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../app/utc_offset.dart';
import '../src/rust/api/types.dart';
import '../study/quiz_question.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/loader.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import 'belief_line.dart';
import 'page.dart';

const _notSaved = 'That could not be saved.';
const _gitHistory =
    'If you keep your learning in Git, older versions there still hold it.';

/// What an erasure can't reach, in the words for where the data is kept.
String _stillThere(AppController app) => app.sync.connected
    ? "GitHub keeps earlier versions, so this is still in the repository's "
          'history.'
    : _gitHistory;

/// A lesson left open forgets the lines and checks it was showing.
Future<void> _forgetInLesson(AppController app) async {
  final study = app.study;
  if (study == null) return;
  study.knowledge.forget();
  await study.rereadThread();
  study.notify();
}

/// **That's not right** on a topic or a sentence about it: **Check me now** or
/// **Start fresh on this**.
Future<bool> thatsNotRight(
  BuildContext context, {
  required String seriesId,
  required String topicId,
  required String title,
}) async {
  final app = AppScope.of(context);
  var checks = const <ConceptQuestion>[];
  try {
    checks = await app.studio.topicChecks(seriesId: seriesId, topicId: topicId);
  } on StudioError catch (e) {
    app.handle(e);
  }
  if (!context.mounted) return false;
  final check = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 680),
    builder: (context) => _NotRight(canCheck: checks.isNotEmpty),
  );
  if (check == null || !context.mounted) return false;
  if (check) {
    final answered = await openScreen<bool>(
      context,
      _CheckRun(seriesId: seriesId, title: title, checks: checks),
    );
    if (answered != true) return false;
    await app.refresh();
  } else {
    tellUtcOffset(app.studio);
    final done = await app.mutate(
      () => app.studio.startFreshOn(seriesId: seriesId, topicId: topicId),
      _notSaved,
    );
    if (!done) return false;
  }
  await _forgetInLesson(app);
  return true;
}

class _NotRight extends StatelessWidget {
  const _NotRight({required this.canCheck});
  final bool canCheck;

  Widget _choice(
    BuildContext context,
    String title,
    String words,
    VoidCallback? onTap,
  ) => Tappable(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: context.text.button.copyWith(
                color: onTap == null ? context.colors.ink2 : null,
              ),
            ),
            Text(
              words,
              style: context.text.small.copyWith(color: context.colors.ink2),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.only(top: 8, bottom: 16 + context.bottomInset),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _choice(
          context,
          'Check me now',
          canCheck
              ? "Two or three questions; whatever happens is what I'll go by"
              : 'This course has no check on it.',
          canCheck ? () => Navigator.pop(context, true) : null,
        ),
        _choice(
          context,
          'Start fresh on this',
          "I'll go only by what you do from now on. Your course review dates "
              "don't change.",
          () => Navigator.pop(context, false),
        ),
      ],
    ),
  );
}

/// **Check me now**: ordinary evidence, outside any lesson.
class _CheckRun extends StatefulWidget {
  const _CheckRun({
    required this.seriesId,
    required this.title,
    required this.checks,
  });
  final String seriesId;
  final String title;
  final List<ConceptQuestion> checks;

  @override
  State<_CheckRun> createState() => _CheckRunState();
}

class _CheckRunState extends State<_CheckRun> {
  int _index = 0;
  late ConceptQuestion _question = widget.checks.first;
  var _state = QuizState();
  ConceptCheckResult? _result;
  bool _answered = false;

  Future<void> _check() async {
    final app = AppScope.of(context);
    final state = _state;
    final choice = state.selected;
    if (choice == null || state.busy) return;
    setState(() => state.busy = true);
    ConceptCheckResult? result;
    tellUtcOffset(app.studio);
    try {
      result = await app.studio.answerConceptCheck(
        answer: ConceptCheckAnswer(
          seriesId: widget.seriesId,
          conceptId: _question.conceptId,
          quizId: _question.quizId,
          answerIndex: choice,
          confidence: state.confidence,
        ),
      );
    } on StudioError catch (e) {
      app.handle(e, 'Your answer could not be saved.');
    }
    if (!mounted) return;
    setState(() {
      state.busy = false;
      if (result == null) return;
      _answered = true;
      _result = result;
      state.result = QuizResult(
        verdict: QuizVerdict(
          correct: result.correct,
          answerIndex: choice,
          correctIndex: result.correctIndex,
          explanation: result.explanationMd,
          highConfidenceMiss: false,
        ),
        closedGaps: const [],
        openedGaps: const [],
      );
    });
  }

  void _next(ConceptQuestion question) => setState(() {
    _question = question;
    _state = QuizState();
    _result = null;
  });

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final last = _index + 1 >= widget.checks.length;
    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) Navigator.of(context).pop(_answered);
      },
      child: KnowledgePage(
        title: 'Check me now · ${widget.title}',
        children: [
          QuizCard(
            key: ValueKey(_state),
            quiz: QuizView(
              quizId: _question.quizId,
              prompt: _question.promptMd,
              choices: _question.choices,
              attempts: 0,
            ),
            state: _state,
            heading: 'Check ${_index + 1} of ${widget.checks.length}',
            changed: () => setState(() {}),
            onCheck: _check,
          ),
          if (result != null) ...[
            if (result.line case final line?) ...[
              const SizedBox(height: 16),
              BeliefLineView(line, seriesId: widget.seriesId),
            ],
            if (result.bridgeMd case final bridge?) ...[
              const SizedBox(height: 16),
              TeacherVoice(
                child: MarkdownView(bridge, style: voiceStyle(context)),
              ),
            ],
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: result.next != null
                  ? AppButton(
                      'Try again',
                      kind: ButtonKind.filled,
                      onPressed: () => _next(result.next!),
                    )
                  : !last
                  ? AppButton(
                      'Next check',
                      kind: ButtonKind.filled,
                      onPressed: () => _next(widget.checks[++_index]),
                    )
                  : AppButton(
                      'Done',
                      kind: ButtonKind.filled,
                      onPressed: () => Navigator.of(context).pop(true),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// **Remove** on a teacher sentence. Take it off the screen when calling: it is
/// removed once the five seconds of **Undo** are over. False when undone (put
/// it back) or when it could not be removed.
Future<bool> removeSentence(
  BuildContext context, {
  required String seriesId,
  required String topicId,
  required String section,
  required String text,
}) {
  final app = AppScope.of(context);
  final done = Completer<bool>();
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? bar;
  final timer = Timer(const Duration(seconds: 5), () async {
    bar?.close();
    done.complete(
      await app.mutate(
        () => app.studio.removePageSentence(
          seriesId: seriesId,
          topicId: topicId,
          section: section,
          text: text,
        ),
        'The sentence could not be removed.',
      ),
    );
  });
  final messenger = app.messengerKey.currentState?..clearSnackBars();
  bar = messenger?.showSnackBar(
    SnackBar(
      margin: app.toastMargin,
      duration: const Duration(seconds: 5),
      content: const Text('Removed.'),
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () {
          if (!timer.isActive) return;
          timer.cancel();
          done.complete(false);
        },
      ),
    ),
  );
  bar?.closed.then((_) => bar = null);
  return done.future;
}

/// **Edit** on a teacher sentence: reworded, it becomes the learner's.
Future<bool> editSentence(
  BuildContext context, {
  required String seriesId,
  required String topicId,
  required String text,
}) async {
  final app = AppScope.of(context);
  final words = await showDialog<String>(
    context: context,
    builder: (context) => _SentenceDialog(text),
  );
  if (words == null || words.isEmpty || words == text) return false;
  var changed = false;
  final done = await app.mutate(() async {
    final page = await app.studio.topicPage(
      seriesId: seriesId,
      topicId: topicId,
    );
    if (!page.text.contains(text)) return;
    changed = true;
    await app.studio.saveTopicPage(
      seriesId: seriesId,
      topicId: topicId,
      base: page.text,
      text: page.text.replaceFirst(text, words),
    );
  }, _notSaved);
  if (done && !changed) {
    app.toast('That sentence has changed since. Open the topic to edit it.');
  }
  return done && changed;
}

class _SentenceDialog extends StatefulWidget {
  const _SentenceDialog(this.text);
  final String text;

  @override
  State<_SentenceDialog> createState() => _SentenceDialogState();
}

class _SentenceDialogState extends State<_SentenceDialog> {
  late final _words = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "If you change my sentence it becomes yours, and I'll stop "
            'updating it.',
            style: context.text.small,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _words,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            style: context.text.bodySmall,
          ),
        ],
      ),
    ),
    actions: [
      AppButton(
        'Done',
        kind: ButtonKind.filled,
        onPressed: () => Navigator.pop(context, _words.text.trim()),
      ),
      AppButton('Cancel', onPressed: () => Navigator.pop(context)),
    ],
  );
}

/// **Delete this page**, after its confirmation.
Future<bool> deletePage(
  BuildContext context, {
  required String topicId,
  required String title,
}) async {
  final app = AppScope.of(context);
  final yes = await confirm(
    context,
    message:
        'Delete the page about $title? This removes the text you see. Your '
        'answers on it stay, and so does the record of what I wrote here '
        'before, so I may write on it again. To remove those too, use Erase '
        'this topic.',
    action: 'Delete',
  );
  if (!yes) return false;
  final done = await app.mutate(
    () => app.studio.deleteTopicPage(topicId: topicId),
    'The page could not be deleted.',
  );
  if (done) app.toast('Deleted the page about $title.');
  return done;
}

String _kept(int notes) => switch (notes) {
  0 => '',
  1 => ' One note stays, no longer under a topic.',
  _ => ' $notes notes stay, no longer under a topic.',
};

/// **Erase this topic…**, after its confirmation.
Future<bool> eraseTopic(
  BuildContext context, {
  required String topicId,
  required String title,
}) async {
  final app = AppScope.of(context);
  final yes = await confirm(
    context,
    message:
        'Erase $title? Your answers on it, what I worked out, its page and what '
        'I told you about it in your lesson conversations all go. Your '
        "messages, notes and highlights stay. Your place in the course doesn't "
        'change. ${_stillThere(app)}',
    action: 'Erase',
  );
  if (!yes) return false;
  EraseOutcome? out;
  final done = await app.mutate(
    () async => out = await app.studio.eraseTopic(topicId: topicId),
    'The topic could not be erased.',
  );
  if (!done) return false;
  await _forgetInLesson(app);
  app.toast('Erased $title.${_kept(out!.notesLeft)}');
  return true;
}

/// **Erase everything my teacher knows…**, behind a full screen that says what
/// goes and what stays.
Future<bool> eraseEverything(BuildContext context) async {
  final app = AppScope.of(context);
  if (await openScreen<bool>(context, const _EraseAll()) != true) return false;
  EraseOutcome? out;
  final done = await app.mutate(
    () async => out = await app.studio.eraseKnowledge(),
    'Nothing could be erased.',
  );
  if (!done) return false;
  await _forgetInLesson(app);
  app.toast('Erased everything I knew about you.${_kept(out!.notesLeft)}');
  return true;
}

class _EraseAll extends StatefulWidget {
  const _EraseAll();

  @override
  State<_EraseAll> createState() => _EraseAllState();
}

class _EraseAllState extends State<_EraseAll> {
  String _typed = '';

  @override
  Widget build(BuildContext context) {
    final text = context.text;
    void erase() => Navigator.of(context).pop(true);
    // A keyboard types the word; a finger holds the button (UX §7.10.8).
    final typing = context.layout.expanded;
    return KnowledgePage(
      title: 'Erase everything my teacher knows',
      children: [
        Text('What goes', style: text.button),
        const SizedBox(height: 4),
        Text(
          'Every record of what you answered, asked and told me, all topic '
          'pages, and what I told you about yourself in your lesson '
          'conversations.',
          style: text.body,
        ),
        const SizedBox(height: 16),
        Text('What stays', style: text.button),
        const SizedBox(height: 4),
        Text(
          'Your place in each course and your review dates. The rest of your '
          'conversations with the teacher in each lesson. Your notes, '
          'highlights and handwriting. Use Reset progress or delete notes '
          'separately.',
          style: text.body,
        ),
        const SizedBox(height: 16),
        Text(_stillThere(AppScope.of(context)), style: text.body),
        const SizedBox(height: 24),
        if (typing) ...[
          TextField(
            style: text.label,
            decoration: const InputDecoration(hintText: 'Type ERASE'),
            onChanged: (v) => setState(() => _typed = v.trim()),
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (typing)
              AppButton(
                'Erase everything',
                kind: ButtonKind.danger,
                onPressed: _typed == 'ERASE' ? erase : null,
              )
            else
              _HoldButton('Hold to erase everything', onHeld: erase),
            AppButton('Cancel', onPressed: () => Navigator.of(context).pop()),
          ],
        ),
      ],
    );
  }
}

/// Acts once it has been held down; letting go sooner does nothing.
class _HoldButton extends StatefulWidget {
  const _HoldButton(this.label, {required this.onHeld});
  final String label;
  final VoidCallback onHeld;

  @override
  State<_HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<_HoldButton>
    with SingleTickerProviderStateMixin {
  late final _held =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1500),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) widget.onHeld();
      });

  @override
  void dispose() {
    _held.dispose();
    super.dispose();
  }

  void _release() {
    if (!_held.isCompleted) _held.reset();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      // A screen reader's long press is the hold.
      onLongPress: widget.onHeld,
      child: GestureDetector(
        onTapDown: (_) => _held.forward(),
        onTapUp: (_) => _release(),
        onTapCancel: _release,
        child: AnimatedBuilder(
          animation: _held,
          builder: (context, child) => Container(
            constraints: const BoxConstraints(minHeight: 48),
            decoration: BoxDecoration(
              border: Border.all(color: c.sevSevere),
              borderRadius: BorderRadius.circular(8),
              gradient: LinearGradient(
                colors: [
                  c.sevSevere.withValues(alpha: 0.24),
                  c.sevSevere.withValues(alpha: 0.24),
                  c.surface,
                  c.surface,
                ],
                stops: [0, _held.value, _held.value, 1],
              ),
            ),
            child: child,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text(
              widget.label,
              style: context.text.button.copyWith(color: c.sevSevere),
            ),
          ),
        ),
      ),
    );
  }
}

/// Turns **Pause** on or off. An open lesson goes quiet at once.
Future<bool> setTeacherPaused(BuildContext context, bool paused) async {
  final app = AppScope.of(context);
  final done = await app.mutate(
    () => app.studio.setPaused(paused: paused),
    _notSaved,
  );
  if (done && paused) await _forgetInLesson(app);
  return done;
}

/// **Pause**, as it stands in Settings → Teacher.
class PauseSwitch extends StatelessWidget {
  const PauseSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Loader<bool>(
      id: 'paused',
      version: app.version,
      load: () => app.studio.paused(),
      errorBuilder: (context) => const SizedBox.shrink(),
      builder: (context, paused) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('Pause', style: context.text.label),
        subtitle: Text(
          paused
              ? "Paused. I'm teaching every lesson the same way for everyone "
                    'and not adding here. Your progress and reviews continue.'
              : 'Stop using and adding to what I know about you.',
          style: context.text.small.copyWith(color: context.colors.ink2),
        ),
        value: paused,
        onChanged: (on) => setTeacherPaused(context, on),
      ),
    );
  }
}
