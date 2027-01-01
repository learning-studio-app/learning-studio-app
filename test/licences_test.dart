import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/papers/licences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PDFium and its parts are on the licence page', () async {
    final entries = await pdfiumLicences().toList();
    final names = entries.map((e) => e.packages.single).toSet();
    for (final part in [
      'pdfium',
      'pdfium-binaries',
      'freetype',
      'icu',
      'zlib',
    ]) {
      expect(names, contains('PDFium: $part'));
    }
    for (final entry in entries) {
      expect(entry.paragraphs, isNotEmpty);
    }
  });
}
