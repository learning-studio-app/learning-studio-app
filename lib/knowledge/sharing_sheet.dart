/// What a model on a network may read (R30.14, UX §7.10.7): the one-time
/// question, the same choice in Settings and Your topics, and **What is sent?**.
library;

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../settings/providers.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/loader.dart';
import '../widgets/teacher_line.dart';

const _yes = "Yes, for this lesson's pages and notes";
const _no = 'No';

/// Who reads it, by name, and the server it goes to.
({String who, String server}) _reader(
  AppController app,
  TeacherSharing sharing,
) {
  final profile = activeProfile(app.settings);
  if (profile == null) {
    final kind = sharing.provider;
    return (who: kind == null ? 'the model' : providerName(kind), server: '');
  }
  final uri = Uri.tryParse(profile.baseUrl);
  final server = uri == null || uri.host.isEmpty
      ? profile.baseUrl
      : uri.hasPort
      ? '${uri.host}:${uri.port}'
      : uri.host;
  final named =
      profile.kind != ProviderKind.local &&
      profile.baseUrl == defaultBaseUrl(profile.kind);
  return (
    who: named ? providerName(profile.kind) : 'the model on $server',
    server: profile.kind == ProviderKind.openRouter && named
        ? '$server, which passes it to the provider of the model you chose'
        : server,
  );
}

String _question(String who) =>
    'May $who read your topic pages, your About you page and your notes for '
    "the lesson you're in?";

/// The question on screen, so that turns starting together ask it once.
final _asking = Expando<Future<void>>();

/// Asks before the first turn to a server that has not been answered for. Does
/// nothing for a model on this device, once answered, or while paused. Closed
/// without an answer, nothing from a page or note is sent and it asks again.
Future<void> askSharing(BuildContext context, StudyController study) {
  final app = study.app;
  return _asking[app] ??= _ask(
    context,
    study,
  ).whenComplete(() => _asking[app] = null);
}

Future<void> _ask(BuildContext context, StudyController study) async {
  final app = study.app;
  final TeacherSharing sharing;
  try {
    sharing = await app.studio.teacherSharing();
    if (!sharing.needsChoice || sharing.choice != ShareChoice.notAsked) return;
    if (await app.studio.paused()) return;
  } on StudioError catch (e) {
    app.handle(e);
    return;
  }
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 680),
    builder: (context) => _Ask(study: study, sharing: sharing),
  );
}

class _Ask extends StatelessWidget {
  const _Ask({required this.study, required this.sharing});
  final StudyController study;
  final TeacherSharing sharing;

  Future<void> _answer(BuildContext context, bool share) async {
    final app = study.app;
    final navigator = Navigator.of(context);
    final saved = await app.mutate(
      () => app.studio.setTeacherSharing(share: share),
      'Your answer could not be saved.',
    );
    if (saved) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final app = study.app;
    final (:who, :server) = _reader(app, sharing);
    final start = who[0].toUpperCase() + who.substring(1);
    // The same button for both, so neither is the easier one.
    Widget choice(String label, bool share) => AppButton(
      label,
      kind: ButtonKind.outlined,
      expand: true,
      onPressed: () => _answer(context, share),
    );
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 20, 16, 16 + context.bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TeacherVoice(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(_question(who), style: voiceStyle(context)),
                ),
                const SizedBox(height: 8),
                Text(
                  'It helps it answer in your terms. Without it, $start still '
                  "gets what I've worked out about these topics (for example "
                  '"not used for a while"), but none of your words.',
                  style: voiceStyle(context),
                ),
              ],
            ),
          ),
          if (server.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('It goes to $server.', style: context.text.label),
          ],
          const SizedBox(height: 16),
          if (context.layout.compact) ...[
            choice(_yes, true),
            const SizedBox(height: 8),
            choice(_no, false),
          ] else
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: choice(_yes, true)),
                  const SizedBox(width: 12),
                  Expanded(child: choice(_no, false)),
                ],
              ),
            ),
          Align(
            child: LinkText(
              'Show exactly what is sent',
              onTap: () => showWhatIsSent(context, study: study),
            ),
          ),
        ],
      ),
    );
  }
}

/// **What is sent?**: first what is said about the learner for the step in
/// hand, when there is one, then the rest of the request.
Future<void> showWhatIsSent(BuildContext context, {StudyController? study}) {
  final app = AppScope.of(context);
  final lesson = study ?? app.study;
  return showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (lesson != null) _AboutYou(study: lesson),
              Text(whatIsSent, style: context.text.body),
              const SizedBox(height: 16),
              AppButton(
                'Close',
                autofocus: true,
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// What the core sends, as headed parts of plain text. Its tags and escapes
/// are for the model; **Show the exact text** has them.
List<({String? title, String body})> readableSent(String sent) {
  const titles = {
    'beliefs': 'About these topics',
    'learner_page': 'About me',
    'topic_page': 'Topic page',
    'note': 'Your note',
    'refresher': 'A refresher waiting',
    'allowed_nudge': 'A suggestion the teacher may make',
  };
  // `&amp;` last, so that a written `&lt;` stays as it was written.
  String plain(String s) =>
      s.replaceAll('&lt;', '<').replaceAll('&amp;', '&').trim();
  final text = sent.replaceAll(RegExp('</?learner_context>'), '');
  final parts = <({String? title, String body})>[];
  void loose(String s) {
    if (s.trim().isNotEmpty) parts.add((title: null, body: plain(s)));
  }

  var end = 0;
  for (final m in RegExp(
    '<(${titles.keys.join('|')})>(.*?)</\\1>',
    dotAll: true,
  ).allMatches(text)) {
    loose(text.substring(end, m.start));
    end = m.end;
    var title = titles[m[1]]!;
    var body = m[2]!.trim();
    final named = RegExp(r'^Topic: (.*)\n\n').firstMatch(body);
    if (m[1] == 'topic_page' && named != null) {
      title = '$title: ${plain(named[1]!)}';
      body = body.substring(named.end);
    }
    parts.add((title: title, body: plain(body)));
  }
  loose(text.substring(end));
  return parts;
}

class _AboutYou extends StatefulWidget {
  const _AboutYou({required this.study});
  final StudyController study;

  @override
  State<_AboutYou> createState() => _AboutYouState();
}

class _AboutYouState extends State<_AboutYou> {
  bool _exact = false;
  StudyController get study => widget.study;

  @override
  Widget build(BuildContext context) {
    final app = study.app;
    final page = study.anchorStep.segmentId;
    return Loader<(LearnerPreview, TeacherSharing)>(
      id: page,
      version: app.version,
      load: () async => (
        await app.studio.learnerPreview(
          seriesId: study.seriesId,
          lectureId: study.lectureId,
          pageId: page,
        ),
        await app.studio.teacherSharing(),
      ),
      builder: _build,
    );
  }

  Widget _build(BuildContext context, (LearnerPreview, TeacherSharing) data) {
    final (preview, sharing) = data;
    // No model: nothing goes anywhere, so there is nothing to show.
    if (sharing.provider == null) return const SizedBox.shrink();
    final text = context.text;
    final quiet = text.small.copyWith(color: context.colors.ink2);
    final server = _reader(study.app, sharing).server;
    final pagesSent = !sharing.needsChoice || sharing.choice == ShareChoice.yes;
    Widget part(String title, String body, {bool sent = true}) {
      final style = sent
          ? text.small
          : text.small.copyWith(color: context.colors.ink3);
      final pieces = readableSent(body);
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                sent ? title : '$title · Not sent',
                style: text.button,
              ),
            ),
            if (pieces.isEmpty) Text('Nothing for this step.', style: style),
            for (final piece in pieces) ...[
              const SizedBox(height: 8),
              if (piece.title case final heading?)
                Text(
                  heading,
                  style: style.copyWith(fontWeight: FontWeight.w600),
                ),
              Text(piece.body, style: style),
            ],
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text('About you', style: text.heading)),
        Text(
          !sharing.needsChoice
              ? 'Stays on this device.'
              : server.isEmpty
              ? ''
              : 'Goes to $server.',
          style: quiet,
        ),
        if (preview.paused)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Paused: nothing about you is sent.',
              style: text.label,
            ),
          )
        else ...[
          part(
            "What I've worked out (always sent with a model)",
            preview.workedOut,
          ),
          part(
            'Your pages and notes for this lesson (sent only if you agree)',
            preview.pagesAndNotes,
            sent: pagesSent,
          ),
          const SizedBox(height: 8),
          Disclosure(
            title: 'Show the exact text',
            open: _exact,
            onToggle: () => setState(() => _exact = !_exact),
            child: Text(
              [
                preview.workedOut,
                if (preview.pagesAndNotes.isNotEmpty) ...[
                  if (!pagesSent) 'Not sent:',
                  preview.pagesAndNotes,
                ],
              ].join('\n\n'),
              style: quiet,
            ),
          ),
        ],
        const Rule(space: 16),
      ],
    );
  }
}

/// The choice as it stands, in Settings → Teacher and at the foot of Your
/// topics. Nothing without a model.
class SharingChoice extends StatelessWidget {
  const SharingChoice({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Loader<TeacherSharing>(
      id: 'sharing',
      version: app.version,
      load: () => app.studio.teacherSharing(),
      errorBuilder: (context) => const SizedBox.shrink(),
      builder: (context, sharing) {
        if (sharing.provider == null) return const SizedBox.shrink();
        final text = context.text;
        final quiet = text.small.copyWith(color: context.colors.ink2);
        final (:who, :server) = _reader(app, sharing);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text('What a model sees', style: text.button),
              ),
              const SizedBox(height: 4),
              if (!sharing.needsChoice)
                Text(
                  'Your pages and notes for the lesson stay on this device.',
                  style: text.label,
                )
              else ...[
                Text(_question(who), style: text.label),
                if (server.isNotEmpty)
                  Text('It goes to $server.', style: quiet),
                const SizedBox(height: 8),
                // Two rows of one size, so neither answer is the easier one.
                RadioGroup<ShareChoice>(
                  groupValue: sharing.choice,
                  onChanged: (choice) => app.mutate(
                    () => app.studio.setTeacherSharing(
                      share: choice == ShareChoice.yes,
                    ),
                    'Your answer could not be saved.',
                  ),
                  child: Column(
                    children: [
                      for (final (choice, label) in const [
                        (ShareChoice.yes, _yes),
                        (ShareChoice.no, _no),
                      ])
                        RadioListTile<ShareChoice>(
                          value: choice,
                          contentPadding: EdgeInsets.zero,
                          title: Text(label, style: text.label),
                        ),
                    ],
                  ),
                ),
                if (sharing.choice == ShareChoice.notAsked)
                  Text(
                    'Not answered yet, so none of your words are sent.',
                    style: quiet,
                  ),
              ],
              LinkText(
                'Show exactly what is sent',
                onTap: () => showWhatIsSent(context),
              ),
            ],
          ),
        );
      },
    );
  }
}
