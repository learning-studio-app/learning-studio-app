import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/media_frame.dart';
import '../study/quiz_question.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/marks.dart';
import '../widgets/teacher_line.dart';
import '../widgets/markdown/maths.dart';
import 'card_frame.dart';
import 'card_scope.dart';

// The cards that point into the course. The core fills every fact in them.

/// On a narrow window the conversation covers the page it is sending to.
void showStep(BuildContext context, StudyController study, String itemId) {
  if (!context.layout.expanded) study.closeAsk();
  study.goToId(itemId);
}

Widget checkCard(CardScope scope, Map<String, Object?> data) {
  final card = scope.card as Card_Check;
  final step = data['stepNumber'];
  // The question component decides what shows before and after grading, as it
  // does on the step.
  return CardFrame(
    name: 'Check',
    children: [
      QuizQuestion(
        study: scope.study,
        quiz: card.quiz,
        heading: step != null
            ? 'Check from the lesson · step $step'
            : card.quiz.opId != null
            ? 'Check from the review'
            : 'Check from the lesson',
      ),
    ],
  );
}

Widget stepLinkCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final study = scope.study;
    final c = context.colors;
    final segmentId = data['segmentId']! as String;
    final done = data['done']! as bool;
    final kind = StepKind.values.byName(data['kind']! as String);
    final minutes = (data['minutes']! as num).round();
    final here = study.item is TimelineItem_Step && study.id == segmentId;
    final title = plainLabel(
      context,
      'Step ${data['number']} · ${data['title']}',
    );
    final facts = [
      kindName(kind),
      '$minutes min',
      here
          ? 'You are here'
          : done
          ? 'Done'
          : 'Not done yet',
    ];
    return Tappable(
      onTap: here ? null : () => showStep(context, study, segmentId),
      label: '$title, ${facts.join(', ')}',
      radius: 12,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: c.rule),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(kindIcon(kind), size: 20, color: c.ink2),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: context.text.label),
                  Text(
                    facts.join(' · '),
                    style: context.text.small.copyWith(color: c.ink2),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              done ? Icons.check_circle_outline : Icons.circle_outlined,
              size: 20,
              color: done ? c.success : c.ruleStrong,
            ),
          ],
        ),
      ),
    );
  },
);

Widget conceptCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final study = scope.study;
    final concept = (scope.card as Card_Concept).concept;
    final relation = Relation.values.byName(data['relation']! as String);
    final gap = concept.openGapSeverity;
    final key = 'concept:${scope.message.msgId}:${concept.conceptId}';
    return CardFrame(
      name: 'Concept',
      title: concept.title,
      children: [
        MergeSemantics(
          child: Row(
            children: [
              ExcludeSemantics(
                child: gap == null
                    ? Ladder.mastery(concept.status)
                    : SeverityMark(gap),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${gap == null ? conceptStatusWord(concept.status) : severityWord(gap)}'
                  ' · ${relationWords(relation, concept.taughtIn)}',
                  style: context.text.small.copyWith(
                    color: context.colors.ink2,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Clamped(
          data['summaryMd']! as String,
          open: study.open.contains(key),
          onMore: () => study.toggle(key),
        ),
        CardActions([
          AppButton(
            'Open in Concepts',
            kind: ButtonKind.outlined,
            onPressed: () =>
                AppScope.of(context).push(Screen.concept, concept.conceptId),
          ),
        ]),
      ],
    );
  },
);

Widget figureCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final study = scope.study;
    final c = context.colors;
    final media = (scope.card as Card_Figure).media;
    final kind = StepKind.values.byName(data['stepKind']! as String);
    final segmentId = data['segmentId']! as String;
    final step = data['stepNumber'];
    final picture = kind == StepKind.diagram;
    final path = media.localPath;
    final zoom = picture && path != null;
    // A YouTube clip has nothing to download.
    final size = path == null && media.bytes > BigInt.zero
        ? megabytes(media.bytes.toInt())
        : null;
    final where = ['On step $step', ?size].join(' · ');

    Widget placeholder(IconData icon) => Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 120),
      color: c.sunken,
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 32, color: c.ink3),
          const SizedBox(height: 8),
          Text(
            where,
            textAlign: TextAlign.center,
            style: context.text.small.copyWith(color: c.ink2),
          ),
        ],
      ),
    );

    return CardFrame(
      name: 'Figure',
      title: media.title,
      children: [
        Tappable(
          onTap: zoom
              ? () => openZoom(context, media)
              : () => showStep(context, study, segmentId),
          label: [
            media.alt,
            if (zoom) 'Opens zoom view.' else '$where. Go to step $step.',
          ].join(' '),
          alignment: Alignment.center,
          child: zoom
              ? AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ColoredBox(
                    color: c.sunken,
                    child: Image.file(
                      File(path),
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                      errorBuilder: (context, _, _) =>
                          placeholder(Icons.broken_image_outlined),
                    ),
                  ),
                )
              : placeholder(
                  picture
                      ? Icons.account_tree_outlined
                      : Icons.play_circle_outline,
                ),
        ),
        const SizedBox(height: 8),
        Text(data['caption']! as String, style: voiceStyle(context)),
      ],
    );
  },
);

Widget reviewOfferCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final study = scope.study;
    final lectureId = data['lectureId']! as String;
    final stopId = data['stopId']! as String;
    final done = data['done']! as bool;
    final key = 'later:${scope.message.msgId}:$stopId';
    final later = study.open.contains(key);
    final open = !done && !later;
    return CardFrame(
      name: 'Review',
      title: 'Review added',
      children: [
        Text(
          '${data['conceptTitle']} · ${(data['minutes']! as num).round()} min',
          style: voiceStyle(context),
        ),
        if (!open)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              done ? 'Done' : 'Saved for later',
              style: context.text.small.copyWith(color: context.colors.ink2),
            ),
          ),
        CardActions([
          AppButton(
            'Go to review',
            kind: ButtonKind.mark,
            onPressed: !open
                ? null
                : () {
                    if (lectureId == study.lectureId) {
                      showStep(context, study, stopId);
                    } else {
                      AppScope.of(context).openStudy(lectureId, stopId: stopId);
                    }
                  },
          ),
          AppButton('Later', onPressed: !open ? null : () => study.toggle(key)),
        ]),
      ],
    );
  },
);
