/// What a paper's teacher sends, said plainly (R29.17): the sheet before the
/// first message, and **What is sent?**.
library;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../knowledge/sharing_sheet.dart' show readableSent;
import '../settings/providers.dart';
import '../src/rust/api/studio.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/teacher_line.dart';
import 'paper_chat.dart';

const nothingLeaves = 'Nothing leaves this device.';
const pagesQuestion =
    'May it also use your topic pages and your notes for the lesson or paper '
    "you're in?";

String _provider(ProviderProfile p) {
  final own =
      p.kind != ProviderKind.local && p.baseUrl == defaultBaseUrl(p.kind);
  if (own) return providerName(p.kind);
  final host = Uri.tryParse(p.baseUrl)?.host ?? '';
  return host.isEmpty ? p.baseUrl : host;
}

/// Null for an address the rules refuse, which is then never sent to.
String? paperPrivacyLine(Studio studio, ProviderProfile p) {
  final HostClass host;
  try {
    host = studio.hostClass(baseUrl: p.baseUrl);
  } on StudioError {
    return null;
  }
  String sent(String to) =>
      'The passage you select, or the text of the page you are on, and your '
      'question are sent to $to, with what I\'ve worked out about the ideas '
      'this paper leans on. The PDF itself is not.';
  return switch (host) {
    HostClass.thisDevice => nothingLeaves,
    // The same words about what goes, then where, and how.
    HostClass.yourNetwork =>
      '${sent('${_provider(p)} on your network')}'
          '${p.baseUrl.toLowerCase().startsWith('https:') ? '' : ' The connection is not encrypted.'}',
    HostClass.internet => sent(_provider(p)),
  };
}

String _skipKey(ProviderKind kind) => 'papers.noAsk.${kind.name}';

/// Conversations the learner has said **Send** for, since they were opened.
final _agreed = Expando<bool>();

/// Asks before the first message of a paper leaves the device. False when the
/// learner says **Not now**.
Future<bool> allowSending(PaperChat chat, PaperTurnRequest request) async {
  final app = chat.app;
  final profile = chat.profile;
  if (profile == null || chat.hostClass == HostClass.thisDevice) return true;
  if (_agreed[chat] ?? false) return true;
  final sent = await app.studio.paperWhatIsSent(request: request);
  var skip = false;
  try {
    skip = await app.services.secrets.read(_skipKey(profile.kind)) != null;
  } on Object {
    // Without a store it asks each time.
  }
  final answered = chat.thread.any((m) => m.model != null);
  if (!sent.needsConsent && (skip || answered)) return true;
  final context = app.navigatorKey.currentState?.overlay?.context;
  if (context == null || !context.mounted) return false;
  final answer = await showModalBottomSheet<({bool? share, bool skip})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 680),
    builder: (context) => _Sheet(
      line: paperPrivacyLine(app.studio, profile) ?? sent.providerLine,
      consent: sent.needsConsent,
    ),
  );
  if (answer == null) return false;
  if (answer.share case final share?) {
    await app.studio.setTeacherSharing(share: share);
  }
  if (answer.skip) {
    try {
      await app.services.secrets.write(_skipKey(profile.kind), 'yes');
    } on Object {
      // It asks again next time.
    }
  }
  _agreed[chat] = true;
  return true;
}

class _Sheet extends StatefulWidget {
  const _Sheet({required this.line, required this.consent});
  final String line;
  final bool consent;

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  /// Yes or no to pages and notes; unanswered, none of them go.
  bool? _share;
  bool _skip = false;

  @override
  Widget build(BuildContext context) {
    // The same button for both, so neither is the easier one.
    Widget choice(String label, bool share) => AppButton(
      label,
      kind: _share == share ? ButtonKind.mark : ButtonKind.outlined,
      icon: _share == share ? Icons.check : null,
      semanticLabel: _share == share ? '$label, chosen' : label,
      onPressed: () => setState(() => _share = share),
    );
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 20, 16, 16 + context.bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.line, style: voiceStyle(context)),
          if (widget.consent) ...[
            const SizedBox(height: 16),
            Text(pagesQuestion, style: context.text.label),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [choice('Yes', true), choice('No', false)],
            ),
          ],
          const SizedBox(height: 8),
          Semantics(
            container: true,
            child: CheckboxListTile(
              value: _skip,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(
                "Don't ask again for papers",
                style: context.text.label,
              ),
              onChanged: (v) => setState(() => _skip = v ?? false),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AppButton(
                'Send',
                kind: ButtonKind.filled,
                onPressed: () =>
                    Navigator.pop(context, (share: _share, skip: _skip)),
              ),
              AppButton('Not now', onPressed: () => Navigator.pop(context)),
            ],
          ),
        ],
      ),
    );
  }
}

/// **What is sent?**: what would go with a message from where the reader is.
Future<void> showPaperSent(BuildContext context, PaperChat chat) async {
  final app = chat.app;
  PaperSent? sent;
  final line = chat.modelPrivacyLine;
  if (chat.hasModel) {
    try {
      sent = await app.studio.paperWhatIsSent(
        request: await chat.request(
          PaperFocus.general,
          chat.draft,
          chosen: chat.attached,
        ),
      );
    } on StudioError catch (e) {
      app.handle(e);
      return;
    }
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) {
      Widget part(String title, String body) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: context.text.button),
            ),
            for (final piece in readableSent(body)) ...[
              const SizedBox(height: 8),
              if (piece.title case final heading?)
                Text(
                  heading,
                  style: context.text.small.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              Text(piece.body, style: context.text.small),
            ],
          ],
        ),
      );
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line ??
                      (chat.hasModel
                          ? sent?.providerLine ?? ''
                          : courseOnlyPrivacy),
                  style: context.text.body,
                ),
                if (sent != null) ...[
                  if (sent.aboutPaper.isNotEmpty)
                    part('About the paper', sent.aboutPaper),
                  if (sent.aboutYou case final about? when about.isNotEmpty)
                    part('About you', about),
                  if (sent.pagesAndNotes case final pages?
                      when pages.isNotEmpty)
                    part('Your pages and notes', pages),
                  if (sent.passage.isNotEmpty)
                    part('From the paper', sent.passage),
                  if (sent.conversation.isNotEmpty)
                    part('Earlier in this conversation', sent.conversation),
                  if (sent.notesLine.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(sent.notesLine, style: context.text.small),
                    ),
                ],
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
      );
    },
  );
}
