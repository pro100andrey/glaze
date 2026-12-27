/// Inherited theme widget and brightness-aware `BuildContext` lookup.
library;

import 'package:flutter/widgets.dart';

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
  /// It is the data of the nearest [GlazeTheme], or without one
  /// [GlazeThemes.light] or [GlazeThemes.dark] for the brightness of the
  /// platform, dark where that is not known.
  ///
  /// The theme of a design library is not looked at. `GlazeMaterial` of
  /// `glaze_material` sets a [GlazeTheme] from the one of `material_ui`; any
  /// other app sets it by itself:
  ///
  /// ```dart
  /// GlazeTheme(
  ///   data: isDark ? GlazeThemes.githubDark : GlazeThemes.githubLight,
  ///   child: child,
  /// )
  /// ```
  static GlazeThemeData of(BuildContext context) {
    final inherited = maybeOf(context);
    if (inherited != null) {
      return inherited;
    }
    final brightness =
        MediaQuery.maybePlatformBrightnessOf(context) ?? Brightness.dark;
    return brightness == Brightness.light
        ? GlazeThemes.light
        : GlazeThemes.dark;
  }

  /// The data of the nearest [GlazeTheme], or `null` without one.
  static GlazeThemeData? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlazeTheme>()?.data;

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
