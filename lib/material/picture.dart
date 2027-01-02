/// A picture from its bytes: its size, and the widget that draws it turned.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Decodes [bytes] and gives the picture to [builder]; [failed] when this
/// device cannot read it.
class Picture extends StatefulWidget {
  const Picture({
    super.key,
    required this.bytes,
    required this.builder,
    required this.failed,
  });

  final Uint8List bytes;
  final Widget Function(BuildContext context, ui.Image image) builder;
  final Widget failed;

  @override
  State<Picture> createState() => _PictureState();
}

class _PictureState extends State<Picture> {
  ui.Image? _image;
  bool _failed = false;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(Picture old) {
    super.didUpdateWidget(old);
    if (!identical(old.bytes, widget.bytes)) _decode();
  }

  Future<void> _decode() async {
    final asked = ++_asked;
    _failed = false;
    ui.Image? image;
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      image = (await codec.getNextFrame()).image;
      codec.dispose();
    } on Object {
      _failed = true;
    }
    if (!mounted || asked != _asked) return image?.dispose();
    setState(() {
      _image?.dispose();
      _image = image;
    });
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.failed;
    final image = _image;
    return image == null
        ? const SizedBox.expand()
        : widget.builder(context, image);
  }
}

/// [image] turned [turns] quarter turns clockwise, filling its box.
class TurnedImage extends StatelessWidget {
  const TurnedImage(this.image, {super.key, required this.turns});
  final ui.Image image;
  final int turns;

  /// The size of [image] once turned.
  static Size sizeOf(ui.Image image, int turns) => turns.isOdd
      ? Size(image.height.toDouble(), image.width.toDouble())
      : Size(image.width.toDouble(), image.height.toDouble());

  @override
  Widget build(BuildContext context) => RotatedBox(
    quarterTurns: turns % 4,
    child: RawImage(
      image: image,
      fit: BoxFit.fill,
      filterQuality: FilterQuality.medium,
    ),
  );
}

/// The largest box of [of]'s shape inside [room].
Size fitted(Size of, Size room) =>
    applyBoxFit(BoxFit.contain, of, room).destination;
