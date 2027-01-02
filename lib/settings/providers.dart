/// Names, defaults and exact copy for the model providers (R17, UX §7.5,
/// §8.7). Used by the setup page, Today and anything that tags a model reply.
library;

import '../src/rust/api/studio.dart';
import '../src/rust/api/types.dart';

const ollamaUrl = 'http://localhost:11434/v1';
const mlxUrl = 'http://localhost:8080/v1';
const claudePreferred = 'claude-opus-5-6';

String providerName(ProviderKind kind) => switch (kind) {
  ProviderKind.claude => 'Claude',
  ProviderKind.openAi => 'OpenAI',
  ProviderKind.gemini => 'Gemini',
  ProviderKind.openRouter => 'OpenRouter',
  ProviderKind.local => 'Local server',
};

String defaultBaseUrl(ProviderKind kind) => switch (kind) {
  ProviderKind.claude => 'https://api.anthropic.com',
  ProviderKind.openAi => 'https://api.openai.com/v1',
  ProviderKind.gemini =>
    'https://generativelanguage.googleapis.com/v1beta/openai',
  ProviderKind.openRouter => 'https://openrouter.ai/api/v1',
  ProviderKind.local => ollamaUrl,
};

/// The profile the teacher uses, or null when it teaches from the course only.
ProviderProfile? activeProfile(AppSettings settings) => settings.providers
    .where((p) => p.kind == settings.activeProvider)
    .firstOrNull;

/// A cloud provider at its own address; anything else is described by where the
/// address points.
bool _ownAddress(ProviderProfile p) =>
    p.kind != ProviderKind.local && p.baseUrl == defaultBaseUrl(p.kind);

HostClass? _hostClass(Studio studio, String baseUrl) {
  try {
    return studio.hostClass(baseUrl: baseUrl);
  } on StudioError {
    return null;
  }
}

String _host(String baseUrl) {
  final host = Uri.tryParse(baseUrl)?.host ?? '';
  return host.isEmpty ? baseUrl : host;
}

String hostClassWords(HostClass host) => switch (host) {
  HostClass.thisDevice => 'this device',
  HostClass.yourNetwork => 'your network',
  HostClass.internet => 'internet',
};

/// The short form of the privacy line, after the model's name on Today.
String whereItRuns(Studio studio, ProviderProfile p) {
  if (_ownAddress(p)) {
    return switch (p.kind) {
      ProviderKind.claude => 'run by Anthropic',
      ProviderKind.openAi => 'run by OpenAI',
      ProviderKind.gemini => 'run by Google',
      ProviderKind.openRouter => 'run by OpenRouter',
      ProviderKind.local => 'on ${_host(p.baseUrl)}',
    };
  }
  return switch (_hostClass(studio, p.baseUrl)) {
    HostClass.thisDevice => 'on this device',
    HostClass.yourNetwork => 'on your network',
    _ => 'on ${_host(p.baseUrl)}',
  };
}

const courseOnlyPrivacy = 'Nothing you write leaves this device.';

/// UX §8.7, by kind and host class. Null for an address the rules refuse.
String? privacyLine(Studio studio, ProviderProfile p) {
  if (_ownAddress(p)) {
    String sent(String to) =>
        'What you write in a lesson or a paper, with the page you are on, is sent to '
        '$to using your key.';
    return switch (p.kind) {
      ProviderKind.claude => sent('Anthropic'),
      ProviderKind.openAi => sent('OpenAI'),
      ProviderKind.gemini => sent('Google'),
      _ =>
        'What you write in a lesson or a paper, with the page you are on, is sent to '
            'OpenRouter, which passes it to the provider of the model you '
            'chose.',
    };
  }
  final host = _host(p.baseUrl);
  return switch (_hostClass(studio, p.baseUrl)) {
    null => null,
    HostClass.thisDevice =>
      'Stays on this device. Nothing you write leaves this device.',
    HostClass.yourNetwork =>
      'What you write in a lesson or a paper, with the page you are on, is '
          'sent to $host on your network and nowhere else.'
          '${p.baseUrl.toLowerCase().startsWith('https:') ? '' : ' The connection is not encrypted.'}',
    HostClass.internet =>
      'Sent to $host. Learning Studio does not know who runs that server.',
  };
}

const whatIsSent =
    'Sent to the model: what you wrote; the text of the page you are on; once '
    'you have tried its checks, the teacher\'s notes and worked examples for '
    'it; which of its checks you have not tried, by topic only; the lesson\'s '
    'concept names, marking any with an open gap or in review; '
    'your open reviews, missed checks and last question in this lesson; what '
    'the on-device check found; this page\'s recent conversation; and, unless '
    'you have paused, what the app has worked out about this step\'s topics '
    'and the ones they build on, with its reasons in words.\n\n'
    'In a paper: the passage you select, or the text of the page you are on; '
    'the paper\'s title and abstract; its recent conversation; and, unless you '
    'have paused, what the app has worked out about the ideas the paper leans '
    'on. The PDF file is not sent.\n\n'
    'Sent to a model on this device, and to a server only after you agree: the '
    'text of this lesson\'s topic pages, your About you page, and your notes '
    'on these topics.\n\n'
    'Never sent: the wording, choices, answer keys or explanations of checks '
    'you have not tried; the '
    'key idea of a prediction you have not committed; other notes and topic '
    'pages; other pages\' conversations; mastery scores; or anything that '
    'identifies you or this device.';

const privacyStatement =
    'Your progress, answers, questions, conversations and notes stay on this '
    'device and in your own device backups, unless you turn on a teacher model '
    'or sync. There is no account. The app '
    'downloads course files from GitHub, and papers from the address you give. If you turn on a teacher model, what '
    'you write in a lesson or a paper is sent to that model together with the page you are '
    'on; the exact destination is shown where you set it up. If you agree, your '
    'topic pages and notes for the lesson or paper go with it. If you set up sync, your '
    'progress, answers, topic pages and notes are kept in your own private '
    'GitHub repository, and so are your PDFs and pictures up to 50 MB each '
    'unless you switch that off. The repository\'s history keeps deleted ones. '
    'Video links open in '
    'YouTube, outside this app.';

/// `host:port`, as the "Can't reach" line names it.
String hostAndPort(String baseUrl) {
  final uri = Uri.tryParse(baseUrl);
  return uri == null || uri.host.isEmpty ? baseUrl : '${uri.host}:${uri.port}';
}

const keyRejectedLine = 'Key rejected.';
const modelNotFoundLine = 'Model not found on this server.';
const rateLimitedLine = 'Rate-limited. Try again in a moment.';
String unreachableLine(String host) =>
    "Can't reach $host. Is the server running?";
String serverErrorLine(int? status) =>
    status == null ? 'Server error.' : 'Server error ($status).';

/// The one line a test ends in (UX §7.5).
String testLine(ProviderTest result) {
  final failure = result.failure;
  if (failure == null) {
    return 'Works · ${result.latencyMs} ms · ${result.model}';
  }
  return switch (failure.kind) {
    FailureKind.keyRejected => keyRejectedLine,
    FailureKind.modelNotFound => modelNotFoundLine,
    FailureKind.rateLimited => rateLimitedLine,
    FailureKind.offline ||
    FailureKind.unreachable ||
    FailureKind.timeout => unreachableLine(failure.host),
    FailureKind.server ||
    FailureKind.refused => serverErrorLine(failure.status),
  };
}
