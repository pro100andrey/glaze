/// Inherited theme widget and brightness-aware `BuildContext` lookup.
library;

import 'package:material_ui/material_ui.dart';

import 'glaze_theme_data.dart';
import 'presets.dart';

/// Supplies a [GlazeThemeData] to descendant `glaze_flutter` widgets.
final class GlazeTheme extends InheritedTheme {
  /// Creates a [GlazeTheme] providing [data] to [child].
  const GlazeTheme({required this.data, required super.child, super.key});

  /// Theme configuration exposed to descendants.
  final GlazeThemeData data;

  /// Resolves the effective [GlazeThemeData] for [context].
  ///
  /// Lookup order:
  /// 1. Nearest [GlazeTheme] ancestor.
  /// 2. `Theme.of(context).extension<GlazeThemeData>()`.
  /// 3. [GlazeThemes.light] or [GlazeThemes.dark] matching the ambient theme
  ///    brightness (defaulting to [GlazeThemes.dark]).
  static GlazeThemeData of(BuildContext context) {
    final inherited = context.dependOnInheritedWidgetOfExactType<GlazeTheme>();
    if (inherited != null) {
      return inherited.data;
    }
    if (context.findAncestorWidgetOfExactType<Theme>() != null) {
      final theme = Theme.of(context);
      final extension = theme.extension<GlazeThemeData>();
      if (extension != null) {
        return extension;
      }
      return theme.brightness == Brightness.light
          ? GlazeThemes.light
          : GlazeThemes.dark;
    }
    final brightness =
        MediaQuery.maybePlatformBrightnessOf(context) ?? Brightness.dark;
    return brightness == Brightness.light
        ? GlazeThemes.light
        : GlazeThemes.dark;
  }

  @override
  bool updateShouldNotify(GlazeTheme oldWidget) => data != oldWidget.data;

  @override
  Widget wrap(BuildContext context, Widget child) =>
      GlazeTheme(data: data, child: child);
}

/// Safe `BuildContext` accessor for [GlazeThemeData].
extension GlazeThemeBuildContext on BuildContext {
  /// Returns the effective [GlazeThemeData] using [GlazeTheme.of].
  GlazeThemeData get glazeTheme => GlazeTheme.of(this);
}
