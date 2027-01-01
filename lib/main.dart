import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'app/app.dart';
import 'app/app_controller.dart';
import 'app/services.dart';
import 'src/rust/api/studio.dart';
import 'src/rust/api/types.dart';
import 'src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    MediaKit.ensureInitialized();
  } catch (_) {
    // Without libmpv the animation steps fall back to their transcripts.
  }
  LicenseRegistry.addLicense(() async* {
    for (final font in [
      'notoserif',
      'stixtwomath',
      'juliamono',
      'ibmplexsans',
    ]) {
      yield LicenseEntryWithLineBreaks([
        'font: $font',
      ], await rootBundle.loadString('assets/fonts/licenses/$font-OFL.txt'));
    }
  });
  try {
    await RustLib.init();
    final studio = await Studio.open(
      config: CoreConfig(
        dataDir: (await getApplicationSupportDirectory()).path,
        catalogJson: await rootBundle.loadString('assets/catalog.json'),
        pinsJson: await rootBundle.loadString('assets/course_pins.json'),
      ),
    );
    final controller = AppController(studio, Services.platform());
    runApp(LearningStudioApp(controller: controller));
    await controller.start();
  } catch (e) {
    runApp(_StartFailure('$e'));
  }
}

class _StartFailure extends StatelessWidget {
  const _StartFailure(this.detail);
  final String detail;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: SelectableText('Learning Studio could not start.\n\n$detail'),
        ),
      ),
    ),
  );
}
