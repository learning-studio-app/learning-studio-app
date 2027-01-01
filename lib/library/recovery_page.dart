import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../settings/data_actions.dart';
import '../widgets/controls.dart';

class RecoveryPage extends StatelessWidget {
  const RecoveryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    Future<void> reopen() async {
      final id = app.seriesId;
      app.stack = const [AppRoute(Screen.library)];
      await app.refresh();
      if (id != null) await app.openCourse(id);
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32)
            .add(EdgeInsets.only(bottom: context.bottomInset)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Your saved progress could not be read.',
                  style: context.text.display,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Nothing has been deleted. Export a copy first, then start '
                'fresh or import a backup.',
                style: context.text.body,
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  AppButton(
                    'Export data',
                    kind: ButtonKind.filled,
                    onPressed: () => exportData(app),
                  ),
                  AppButton(
                    'Import data',
                    kind: ButtonKind.outlined,
                    onPressed: () async {
                      if (await importData(context, app)) await reopen();
                    },
                  ),
                  AppButton(
                    'Start fresh',
                    kind: ButtonKind.danger,
                    onPressed: () async {
                      await app.studio.startFresh();
                      app.study?.dispose();
                      app.study = null;
                      await reopen();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
