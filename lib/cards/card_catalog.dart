import 'package:a2ui_core/a2ui_core.dart' show Catalog, FunctionImplementation;
import 'package:a2ui_flutter/a2ui_flutter.dart' show ComponentImplementation;
import 'package:json_schema_builder/json_schema_builder.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../src/rust/api/types.dart';
import 'card_scope.dart';
import 'content_cards.dart';
import '../papers/paper_cards.dart';
import 'course_cards.dart';
import 'figure_cards.dart';
import 'result_card.dart';

const cardCatalogId = 'learningstudio.cards';

/// The A2UI component for a validated card. Plain facts travel as properties;
/// core records the shell acts on stay typed, in [CardScope].
Map<String, Object?> cardComponent(Card card) {
  final (String type, Map<String, Object?> data) = switch (card) {
    Card_Check(:final segmentId, :final stepNumber) => (
      'Check',
      {'segmentId': ?segmentId, 'stepNumber': ?stepNumber},
    ),
    Card_StepLink() => (
      'StepLink',
      {
        'segmentId': card.segmentId,
        'number': card.number,
        'title': card.title,
        'kind': card.kind.name,
        'minutes': card.minutes,
        'done': card.done,
      },
    ),
    Card_Concept() => (
      'Concept',
      {'relation': card.relation.name, 'summaryMd': card.summaryMd},
    ),
    Card_Figure() => (
      'Figure',
      {
        'caption': card.caption,
        'stepKind': card.stepKind.name,
        'segmentId': card.segmentId,
        'stepNumber': card.stepNumber,
      },
    ),
    Card_Steps(:final title, :final items) => (
      'Steps',
      {'title': ?title, 'items': items},
    ),
    Card_Compare() => (
      'Compare',
      {
        'leftTitle': card.leftTitle,
        'left': card.left,
        'rightTitle': card.rightTitle,
        'right': card.right,
      },
    ),
    Card_Code(:final language, :final code, :final caption) => (
      'Code',
      {'language': ?language, 'code': code, 'caption': ?caption},
    ),
    Card_Result(:final planUpdated) => (
      'Result',
      {'planUpdated': ?planUpdated},
    ),
    Card_LostMe(:final chosenConceptId) => (
      'LostMe',
      {'chosenConceptId': ?chosenConceptId},
    ),
    Card_ReviewOffer() => (
      'ReviewOffer',
      {
        'lectureId': card.lectureId,
        'stopId': card.stopId,
        'conceptTitle': card.conceptTitle,
        'minutes': card.minutes,
        'done': card.done,
      },
    ),
    Card_PageLink(:final page, :final label) => (
      'PageLink',
      {'page': page, 'label': label},
    ),
    Card_Passage(:final pinId, :final page, :final quote) => (
      'Passage',
      {'pinId': pinId, 'page': page, 'quote': quote},
    ),
    Card_Section(:final sectionId, :final title, :final page) => (
      'Section',
      {'sectionId': sectionId, 'title': title, 'page': ?page},
    ),
    // A figure's data stays typed, in [CardScope].
    Card_Plot() => ('Plot', {}),
    Card_Diagram() => ('Diagram', {}),
    Card_Grid() => ('Grid', {}),
    Card_Demo() => ('Demo', {}),
  };
  return {'id': 'root', 'component': type, ...data};
}

ComponentImplementation _item(
  String name,
  Widget Function(CardScope scope, Map<String, Object?> data) build, [
  Map<String, Schema> properties = const {},
  List<String> required = const [],
]) => ComponentImplementation(
  name: name,
  schema: S.object(properties: properties, required: required),
  // The scope must be depended on here to rebuild.
  builder: (context, node, props, buildChild) =>
      Builder(builder: (context) => build(CardScope.of(context), props)),
);

final _text = S.string();
final _number = S.number();
final _flag = S.boolean();
final _list = S.list(items: S.string());

/// Exactly the block cards of UX 6.3; the package's basic catalog is not
/// registered.
/// `Suggestions` are chips above the message box, and `Limit` and `Failure` are
/// states of the turn, not cards.
final cardCatalog = Catalog<ComponentImplementation, FunctionImplementation>(
  id: cardCatalogId,
  components: [
    _item('Plot', figureOf),
    _item('Diagram', figureOf),
    _item('Grid', figureOf),
    _item('Demo', figureOf),
    _item(
      'PageLink',
      pageLinkCard,
      {'page': _number, 'label': _text},
      ['page', 'label'],
    ),
    _item(
      'Passage',
      passageCard,
      {'pinId': _text, 'page': _number, 'quote': _text},
      ['pinId', 'page', 'quote'],
    ),
    _item(
      'Section',
      sectionCard,
      {'sectionId': _text, 'title': _text, 'page': _number},
      ['sectionId', 'title'],
    ),
    _item('Result', resultCard, {'planUpdated': _flag}),
    _item('LostMe', lostMeCard, {'chosenConceptId': _text}),
    _item('Check', checkCard, {'segmentId': _text, 'stepNumber': _number}),
    _item(
      'StepLink',
      stepLinkCard,
      {
        'segmentId': _text,
        'number': _number,
        'title': _text,
        'kind': _text,
        'minutes': _number,
        'done': _flag,
      },
      ['segmentId', 'number', 'title', 'kind', 'minutes', 'done'],
    ),
    _item(
      'Concept',
      (scope, props) => scope.paper == null
          ? conceptCard(scope, props)
          : paperConceptCard(scope, props),
      {'relation': _text, 'summaryMd': _text},
      ['relation', 'summaryMd'],
    ),
    _item(
      'Figure',
      figureCard,
      {
        'caption': _text,
        'stepKind': _text,
        'segmentId': _text,
        'stepNumber': _number,
      },
      ['caption', 'stepKind', 'segmentId', 'stepNumber'],
    ),
    _item('Steps', stepsCard, {'title': _text, 'items': _list}, ['items']),
    _item(
      'Compare',
      compareCard,
      {'leftTitle': _text, 'left': _list, 'rightTitle': _text, 'right': _list},
      ['leftTitle', 'left', 'rightTitle', 'right'],
    ),
    _item(
      'Code',
      codeCard,
      {'language': _text, 'code': _text, 'caption': _text},
      ['code'],
    ),
    _item(
      'ReviewOffer',
      reviewOfferCard,
      {
        'lectureId': _text,
        'stopId': _text,
        'conceptTitle': _text,
        'minutes': _number,
        'done': _flag,
      },
      ['lectureId', 'stopId', 'conceptTitle', 'minutes', 'done'],
    ),
  ],
);
