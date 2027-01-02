import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'app/app_controller.dart';
import 'app/utc_offset.dart';
import 'app/services.dart';
import 'app/startup.dart';
import 'papers/licences.dart';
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
    // The maths fonts arrive inside flutter_math_fork.
    yield LicenseEntryWithLineBreaks([
      'font: katex',
    ], await rootBundle.loadString('assets/fonts/licenses/katex-MIT.txt'));
  });
  LicenseRegistry.addLicense(pdfiumLicences);
  var bridged = false;
  runApp(
    StartGate(
      open: () async {
        if (!bridged) {
          await RustLib.init();
          bridged = true;
        }
        final studio = await Studio.open(
          config: CoreConfig(
            dataDir: (await getApplicationSupportDirectory()).path,
            catalogJson: await rootBundle.loadString('assets/catalog.json'),
            pinsJson: await rootBundle.loadString('assets/course_pins.json'),
          ),
        );
        tellUtcOffset(studio);
        return AppController(studio, Services.platform());
      },
    ),
  );
}
