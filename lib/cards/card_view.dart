import 'dart:convert';

import 'package:a2ui_core/a2ui_core.dart' show MessageProcessor, SurfaceModel;
import 'package:a2ui_flutter/a2ui_flutter.dart'
    show A2uiFallbacks, A2uiSurface, ComponentImplementation;
import 'package:material_ui/material_ui.dart' hide Card;

import '../app/context.dart';
import '../papers/paper_chat.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import 'card_catalog.dart';
import 'card_scope.dart';

/// One card under a teacher message (UX 6.3), rendered by `a2ui_flutter` from
/// our own catalog and nothing else (R23.11).
class CardView extends StatelessWidget {
  const CardView({
    super.key,
    this.study,
    this.paper,
    required this.message,
    required this.card,
  });

  /// Where the card stands: a lesson or a paper.
  final StudyController? study;
  final PaperChat? paper;
  final ThreadMessage message;
  final Card card;

  @override
  Widget build(BuildContext context) => PanelType(
    child: ListenableBuilder(
      listenable: study ?? paper!,
      builder: (context, _) =>
          _Hosted(study: study, paper: paper, message: message, card: card),
    ),
  );
}

const _surfaceId = 'card';

/// Keeps one surface alive for the card, however often the thread rebuilds.
class _Hosted extends StatefulWidget {
  const _Hosted({
    required this.study,
    required this.paper,
    required this.message,
    required this.card,
  });

  final StudyController? study;
  final PaperChat? paper;
  final ThreadMessage message;
  final Card card;

  @override
  State<_Hosted> createState() => _HostedState();
}

class _HostedState extends State<_Hosted> {
  final _processor = MessageProcessor<ComponentImplementation>(
    catalogs: [cardCatalog],
  );
  late final SurfaceModel<ComponentImplementation> _surface;
  String _sent = '';

  @override
  void initState() {
    super.initState();
    _apply('createSurface', {'catalogId': cardCatalogId});
    _surface = _processor.model.getSurface(_surfaceId)!;
    _send();
  }

  void _apply(String type, Map<String, Object?> body) =>
      _processor.processMessages([
        {
          'version': 'v0.9',
          type: {'surfaceId': _surfaceId, ...body},
        },
      ]);

  @override
  void didUpdateWidget(_Hosted old) {
    super.didUpdateWidget(old);
    if (old.card != widget.card) _send();
  }

  void _send() {
    final component = cardComponent(widget.card);
    final json = jsonEncode(component);
    if (json == _sent) return;
    _sent = json;
    _apply('updateComponents', {
      'components': [component],
    });
  }

  @override
  void dispose() {
    _processor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CardScope(
    study: widget.study,
    paper: widget.paper,
    message: widget.message,
    card: widget.card,
    // A component this catalog cannot build is a bug in this file.
    child: A2uiSurface(
      surface: _surface,
      fallbacks: A2uiFallbacks(
        error: (context, info) => throw StateError('card: ${info.error}'),
      ),
    ),
  );
}
