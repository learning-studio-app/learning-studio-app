import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import 'layout.dart';

extension AppContext on BuildContext {
  AppColors get colors => Theme.of(this).extension<AppColors>()!;
  LayoutInfo get layout => LayoutInfo.of(this);

  /// Room a page leaves at the end of its scrolling for the home indicator.
  double get bottomInset => MediaQuery.paddingOf(this).bottom;
  AppText get text => AppText(
    colors,
    compact: layout.compact,
    readingStep: layout.readingStep,
    panel: inPanel,
  );

  /// This is a card in the teacher panel.
  bool get inPanel => dependOnInheritedWidgetOfExactType<PanelType>() != null;
}

/// Below this, reading type is sized for the teacher panel, which is narrow,
/// and not for the lesson page.
class PanelType extends InheritedWidget {
  const PanelType({super.key, required super.child});

  @override
  bool updateShouldNotify(PanelType old) => false;
}
