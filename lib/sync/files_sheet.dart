/// **Keep your PDFs and pictures in step?** (R32.10): asked once per device.
library;

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import 'files_copy.dart';

/// Null when it was put away without an answer.
Future<FilesChoice?> askAboutFiles(
  BuildContext context,
  FilesQuestion question,
) {
  final app = AppScope.of(context);
  final handheld = app.services.connection.handheld;
  final usual = handheld ? FilesChoice.uploadOnWifiOnly : FilesChoice.upload;

  Widget content(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            'Keep your PDFs and pictures in step?',
            style: context.text.heading,
          ),
        ),
        const SizedBox(height: 12),
        Text(questionLine(question), style: context.text.body),
        const SizedBox(height: 16),
        for (final (choice, label) in const [
          (FilesChoice.upload, 'Upload'),
          (FilesChoice.uploadOnWifiOnly, 'Upload on Wi-Fi only'),
          (FilesChoice.keepOnDevice, 'Keep files on this device'),
        ])
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: AppButton(
              label,
              kind: choice == usual ? ButtonKind.filled : ButtonKind.outlined,
              autofocus: choice == usual,
              expand: true,
              onPressed: () => Navigator.pop(context, choice),
            ),
          ),
      ],
    ),
  );

  if (context.layout.compact) {
    return showModalBottomSheet<FilesChoice>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      useSafeArea: true,
      builder: (context) =>
          SizedBox.expand(child: SafeArea(child: content(context))),
    );
  }
  return showDialog<FilesChoice>(
    context: context,
    barrierDismissible: false,
    barrierColor: const Color(0x66000000),
    builder: (context) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: content(context),
      ),
    ),
  );
}
