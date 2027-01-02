/// One crop-and-turn screen for a picture being added (UX §7.12).
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import 'picture.dart';
import 'picture_geometry.dart';
import 'picture_viewer.dart';
import 'rect_handles.dart';

/// What the learner chose: turn the picture [turns] quarter turns clockwise,
/// then keep [crop] of it, in fractions of the turned picture, and call it
/// [name]. [another] asks for a different picture instead.
typedef Crop = ({int turns, PageRect crop, String name, bool another});

/// Null when the learner backs out. [again] names the way to another picture:
/// "Retake" or "Choose another".
Future<Crop?> cropPicture(
  BuildContext context,
  Uint8List bytes, {
  String again = 'Choose another',
  String name = '',
}) => Navigator.of(context, rootNavigator: true).push<Crop>(
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => CropScreen(bytes: bytes, again: again, name: name),
  ),
);

class CropScreen extends StatefulWidget {
  const CropScreen({
    super.key,
    required this.bytes,
    this.again = 'Choose another',
    this.name = '',
  });

  final Uint8List bytes;
  final String again;

  /// What the picture is called unless the learner says otherwise.
  final String name;

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  int _turns = 0;
  PageRect _crop = whole;
  late final _name = TextEditingController(text: widget.name);
  final _nameFocus = FocusNode(debugLabel: 'picture name');

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _turn() => setState(() {
    _turns = (_turns + 1) % 4;
    // The same part of the picture stays chosen.
    _crop = turned(_crop, 1);
  });

  void _pop({bool another = false}) => Navigator.pop<Crop>(context, (
    turns: _turns,
    crop: _crop,
    name: _name.text.trim(),
    another: another,
  ));

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    const step = .02;
    final arrow = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => (-step, 0.0),
      LogicalKeyboardKey.arrowRight => (step, 0.0),
      LogicalKeyboardKey.arrowUp => (0.0, -step),
      LogicalKeyboardKey.arrowDown => (0.0, step),
      _ => null,
    };
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.pop(context);
    } else if (arrow != null && !_nameFocus.hasFocus) {
      final resize = HardwareKeyboard.instance.isShiftPressed;
      setState(
        () => _crop = nudged(
          _crop,
          dx: resize ? 0 : arrow.$1,
          dy: resize ? 0 : arrow.$2,
          dw: resize ? arrow.$1 : 0,
          dh: resize ? arrow.$2 : 0,
          minWidth: .05,
          minHeight: .05,
        ),
      );
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Focus(
        autofocus: true,
        onKeyEvent: _key,
        child: Column(
          children: [
            Row(
              children: [
                AppIconButton(
                  Icons.close,
                  label: 'Cancel',
                  onPressed: () => Navigator.pop(context),
                ),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text('Crop and turn', style: context.text.button),
                  ),
                ),
                AppIconButton(
                  Icons.rotate_90_degrees_cw_outlined,
                  label: 'Turn',
                  onPressed: _turn,
                ),
              ],
            ),
            Expanded(
              child: Padding(
                // Room for a handle at the very edge.
                padding: const EdgeInsets.all(24),
                child: Picture(
                  bytes: widget.bytes,
                  failed: Center(
                    child: Text(unreadablePicture, style: context.text.label),
                  ),
                  builder: (context, image) => LayoutBuilder(
                    builder: (context, constraints) {
                      final size = fitted(
                        TurnedImage.sizeOf(image, _turns),
                        constraints.biggest,
                      );
                      return Center(
                        child: SizedBox(
                          key: const ValueKey('crop stage'),
                          width: size.width,
                          height: size.height,
                          child: Semantics(
                            label:
                                'The picture, ${(_crop.width * 100).round()} '
                                'by ${(_crop.height * 100).round()} percent '
                                'kept. Arrows move the crop, Shift and arrows '
                                'size it.',
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Positioned.fill(
                                  child: TurnedImage(image, turns: _turns),
                                ),
                                Positioned.fill(
                                  child: RectHandles(
                                    size: size,
                                    rect: _crop,
                                    shade: true,
                                    onChanged: (r) => setState(() => _crop = r),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: TextField(
                  controller: _name,
                  focusNode: _nameFocus,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _pop(),
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    isDense: true,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  AppButton(
                    'Use this',
                    kind: ButtonKind.filled,
                    onPressed: _pop,
                  ),
                  AppButton(widget.again, onPressed: () => _pop(another: true)),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
