/// What the bytes of a picked file are, and HEIC turned into PNG, which the core
/// can read.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// The longest edge a picture is kept at.
const pictureEdge = 2000;

enum FileKind { pdf, picture, heic, slides, other }

FileKind fileKind(String name, Uint8List head) {
  final dot = name.lastIndexOf('.');
  final end = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  if (const ['ppt', 'pptx', 'key', 'odp'].contains(end)) return FileKind.slides;
  String at(int from, int to) =>
      head.length < to ? '' : String.fromCharCodes(head.sublist(from, to));
  if (at(0, 5) == '%PDF-') return FileKind.pdf;
  if (at(1, 4) == 'PNG' ||
      (head.length > 2 && head[0] == 0xFF && head[1] == 0xD8) ||
      (at(0, 4) == 'RIFF' && at(8, 12) == 'WEBP')) {
    return FileKind.picture;
  }
  if (at(4, 8) == 'ftyp' &&
      const [
        'heic',
        'heix',
        'heif',
        'hevc',
        'mif1',
        'msf1',
      ].contains(at(8, 12))) {
    return FileKind.heic;
  }
  return FileKind.other;
}

/// [bytes] as a PNG no larger than [pictureEdge]. Null where this platform cannot
/// read them: Linux, and Windows without Microsoft's extensions.
Future<Uint8List?> asPng(Uint8List bytes) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (width, height) {
        final scale = math.min(1.0, pictureEdge / math.max(width, height));
        return ui.TargetImageSize(
          width: (width * scale).round(),
          height: (height * scale).round(),
        );
      },
    );
    final image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    codec.dispose();
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}
