import 'package:material_ui/material_ui.dart';

enum SizeClass { compact, medium, expanded }

/// Every layout decision comes from this value (UX §13).
@immutable
class LayoutInfo {
  const LayoutInfo({
    required this.size,
    required this.pointer,
    required this.keys,
    required this.textScale,
    required this.reduceMotion,
    required this.readingStep,
  });

  final Size size;
  final bool pointer;
  final bool keys;
  final double textScale;
  final bool reduceMotion;
  final int readingStep;

  SizeClass get sizeClass => size.width < 600
      ? SizeClass.compact
      : size.width < 1024
      ? SizeClass.medium
      : SizeClass.expanded;

  bool get compact => sizeClass == SizeClass.compact;
  bool get medium => sizeClass == SizeClass.medium;
  bool get expanded => sizeClass == SizeClass.expanded;
  bool get short => size.height < 480;
  bool get largeText => textScale >= 1.6;
  bool get rail => !compact || short;
  double get margin => compact ? 16 : 32;

  Duration motion(int ms) =>
      reduceMotion ? Duration.zero : Duration(milliseconds: ms);

  static LayoutInfo of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LayoutScope>()!.info;

  @override
  bool operator ==(Object other) =>
      other is LayoutInfo &&
      other.size == size &&
      other.pointer == pointer &&
      other.keys == keys &&
      other.textScale == textScale &&
      other.reduceMotion == reduceMotion &&
      other.readingStep == readingStep;

  @override
  int get hashCode =>
      Object.hash(size, pointer, keys, textScale, reduceMotion, readingStep);
}

class LayoutScope extends InheritedWidget {
  const LayoutScope({super.key, required this.info, required super.child});

  final LayoutInfo info;

  @override
  bool updateShouldNotify(LayoutScope oldWidget) => info != oldWidget.info;
}
