import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../study/study_controller.dart';
import '../widgets/markdown/maths.dart';
import '../widgets/controls.dart';

/// **Choose a concept** for a question the on-device check could not place: this
/// step's concepts first, any other by searching.
Future<void> chooseConcept(
  BuildContext context,
  StudyController study,
  String questionId,
) async {
  final rows = await study.studio.concepts(seriesId: study.seriesId);
  if (!context.mounted) return;
  final here = {for (final ref in study.anchorStep.concepts) ref.conceptId};
  var query = '';
  final chosen = await showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, set) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420, maxHeight: 480),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Search concepts',
                  ),
                  onChanged: (v) => set(() => query = v.toLowerCase()),
                ),
              ),
              Expanded(
                child: ListView(
                  children: [
                    for (final r in rows)
                      if (query.isEmpty
                          ? here.contains(r.conceptId)
                          : r.title.toLowerCase().contains(query))
                        Tappable(
                          onTap: () => Navigator.pop(context, r.conceptId),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              plainLabel(context, r.title),
                              style: context.text.label,
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (chosen != null) await study.chooseConcept(questionId, chosen);
}
