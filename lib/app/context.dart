import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import 'layout.dart';

extension AppContext on BuildContext {
  AppColors get colors => Theme.of(this).extension<AppColors>()!;
  LayoutInfo get layout => LayoutInfo.of(this);
  AppText get text =>
      AppText(colors, compact: layout.compact, readingStep: layout.readingStep);
}
