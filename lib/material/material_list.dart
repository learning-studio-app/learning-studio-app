/// **Your material · n**: the row on a step, its list, and the section in lesson
/// details (UX §7.12).
library;

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../papers/menu.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/markdown/maths.dart';
import '../sync/files_widgets.dart';
import 'add_material.dart';
import 'material_copy.dart';
import 'remove_material.dart';
import 'rename_material.dart';

/// The row under a step's text. Nothing when the step has no material.
class StepMaterialRow extends StatelessWidget {
  const StepMaterialRow({super.key, required this.step});
  final MaterialStep step;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final key = '${step.seriesId}/${step.lectureId}/${step.stepId}';
    return Loader<List<MaterialItem>>(
      id: key,
      version: app.version,
      initial: app.materialSeen[key],
      load: () async => app.materialSeen[key] = await app.studio.stepMaterial(
        seriesId: step.seriesId,
        lectureId: step.lectureId,
        stepId: step.stepId,
      ),
      builder: (context, items) => items.isEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Tappable(
                  onTap: () => _show(context, step),
                  label: 'Your material, ${plural(items.length, 'item')}',
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.attach_file,
                        size: 18,
                        color: context.colors.ink2,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Your material · ${items.length}',
                        style: context.text.label,
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

Future<void> _show(BuildContext context, MaterialStep step) {
  final app = AppScope.of(context);
  return showDialog<void>(
    context: context,
    barrierColor: const Color(0x66000000),
    builder: (dialog) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Your material', style: context.text.heading),
              const SizedBox(height: 8),
              ListenableBuilder(
                listenable: app,
                builder: (context, _) => Loader<List<MaterialItem>>(
                  id: step.stepId,
                  version: app.version,
                  load: () => app.studio.stepMaterial(
                    seriesId: step.seriesId,
                    lectureId: step.lectureId,
                    stepId: step.stepId,
                  ),
                  builder: (context, items) => MaterialRows(
                    items: items,
                    at: step,
                    onOpen: () => Navigator.pop(dialog),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: AppButton(
                  'Close',
                  autofocus: true,
                  onPressed: () => Navigator.pop(dialog),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// **Your material** in lesson details: all of the lesson's, and the way to add
/// to [stepId].
class LectureMaterial extends StatelessWidget {
  const LectureMaterial({
    super.key,
    required this.lectureId,
    required this.stepId,
  });
  final String lectureId;
  final String stepId;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final seriesId = app.seriesId!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Loader<List<MaterialItem>>(
          id: '$seriesId/$lectureId',
          version: app.version,
          load: () => app.studio.lectureMaterial(
            seriesId: seriesId,
            lectureId: lectureId,
          ),
          builder: (context, items) => MaterialRows(
            items: items,
            here: (s) => s.seriesId == seriesId && s.lectureId == lectureId,
          ),
        ),
        AppButton(
          'Add your own material',
          icon: Icons.add,
          kind: ButtonKind.outlined,
          onPressed: () => showAddMaterial(
            context,
            app,
            MaterialStep(
              seriesId: seriesId,
              lectureId: lectureId,
              stepId: stepId,
            ),
          ),
        ),
      ],
    );
  }
}

/// The material, each with its actions. [at] is the step it opens for; without
/// one it opens for the first step it is attached to among [here].
class MaterialRows extends StatelessWidget {
  const MaterialRows({
    super.key,
    required this.items,
    this.at,
    this.here,
    this.onOpen,
  });

  final List<MaterialItem> items;
  final MaterialStep? at;
  final bool Function(MaterialStep)? here;

  /// Before one opens.
  final VoidCallback? onOpen;

  MaterialStep? _step(MaterialItem item) =>
      at ?? item.steps.where(here ?? (_) => true).firstOrNull;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final item in items) _row(context, app, item)],
    );
  }

  Widget _row(BuildContext context, AppController app, MaterialItem item) {
    final paper = item.paper;
    final step = _step(item);
    final number = step?.stepNumber;
    final line = [
      if (at == null && number != null) 'Step $number',
      materialLine(item),
    ].join(' · ');
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Tappable(
                onTap: paper.unreadable
                    ? null
                    : () {
                        onOpen?.call();
                        app.openPaper(paper.paperId, from: step);
                      },
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        plainLabel(context, paper.title),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.body,
                      ),
                      Text(line, style: context.text.meta),
                    ],
                  ),
                ),
              ),
              FileLine(paperId: paper.paperId),
            ],
          ),
        ),
        PaperMenu(
          label: plainLabel(context, 'Actions for ${paper.title}'),
          icon: Icons.more_horiz,
          entries: [
            if (step != null)
              (
                'Remove from this step',
                () => app.mutate(
                  () => app.studio.unlinkMaterial(
                    paperId: paper.paperId,
                    step: step,
                  ),
                  "That couldn't be removed.",
                ),
              ),
            if (paper.kind == MaterialKind.image && !paper.unreadable)
              ('Rename', () => askRename(context, app, paper)),
            ('Delete the material', () => deleteMaterial(context, app, paper)),
          ],
        ),
      ],
    );
  }
}
