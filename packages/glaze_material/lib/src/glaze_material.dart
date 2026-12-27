/// The bridge from a Material theme to the code widgets: [GlazeMaterial].
library;

import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'glaze_theme_extension.dart';

/// Gives the code widgets below it the colors of the ambient [ThemeData], and
/// a `GlazeCodeView` the selection handles and the menu of a [SelectionArea].
///
/// Once in the builder of the app is enough:
///
/// ```dart
/// MaterialApp(
///   builder: (context, child) => GlazeMaterial(child: child!),
/// )
/// ```
///
/// A [GlazeTheme] or a [GlazeSelectionScope] that the app sets above it stays
/// in force. Under a [Theme] of its own, a part of the app needs a
/// [GlazeMaterial] of its own to follow it.
class GlazeMaterial extends StatelessWidget {
  /// Creates a bridge for [child].
  const GlazeMaterial({required this.child, super.key});

  /// The part of the app that has the code widgets.
  final Widget child;

  /// The theme that a [GlazeMaterial] at [context] gives.
  ///
  /// It is the data of the nearest [GlazeTheme] that the app set, or without
  /// one that of the [GlazeThemeExtension] of the ambient [ThemeData], or
  /// without that [GlazeThemes.light] or [GlazeThemes.dark] for the brightness
  /// of the [ThemeData]. Without a [Theme] it is [GlazeTheme.of].
  static GlazeThemeData themeOf(BuildContext context) =>
      _appTheme(context) ?? _materialTheme(context) ?? GlazeTheme.of(context);

  /// The data of the nearest [GlazeTheme] that no [GlazeMaterial] made.
  static GlazeThemeData? _appTheme(BuildContext context) {
    final nearest = context.dependOnInheritedWidgetOfExactType<GlazeTheme>();
    final bridge = context.dependOnInheritedWidgetOfExactType<_Bridge>();
    if (nearest == null || bridge == null) {
      return nearest?.data;
    }
    // A bridge is right below the theme it made: a deeper theme is the app's.
    final themeAt = context
        .getElementForInheritedWidgetOfExactType<GlazeTheme>()!;
    final bridgeAt = context
        .getElementForInheritedWidgetOfExactType<_Bridge>()!;
    return themeAt.depth > bridgeAt.depth ? nearest.data : bridge.appTheme;
  }

  static GlazeThemeData? _materialTheme(BuildContext context) {
    if (context.findAncestorWidgetOfExactType<Theme>() == null) {
      return null;
    }
    final theme = Theme.of(context);
    return theme.extension<GlazeThemeExtension>()?.data ??
        (theme.brightness == Brightness.light
            ? GlazeThemes.light
            : GlazeThemes.dark);
  }

  static Widget _region(BuildContext context, Widget child) {
    final localizations = Localizations.of<MaterialLocalizations>(
      context,
      MaterialLocalizations,
    );
    return localizations == null || Overlay.maybeOf(context) == null
        ? GlazeSelectionScope.plainRegion(context, child)
        : SelectionArea(child: child);
  }

  @override
  Widget build(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<GlazeSelectionScope>();
    return GlazeTheme(
      data: themeOf(context),
      child: _Bridge(
        appTheme: _appTheme(context),
        child: GlazeSelectionScope(
          // That of the app, or of an outer GlazeMaterial, which is _region.
          builder: scope?.builder ?? _region,
          child: child,
        ),
      ),
    );
  }
}

/// Marks the [GlazeTheme] right above it as made by a [GlazeMaterial], so that
/// one further down can tell it from a theme that the app set.
///
/// A dialog gets copies of both, in the order they had.
class _Bridge extends InheritedTheme {
  const _Bridge({required this.appTheme, required super.child});

  /// The theme that the app set above, if any.
  final GlazeThemeData? appTheme;

  @override
  bool updateShouldNotify(_Bridge oldWidget) => appTheme != oldWidget.appTheme;

  @override
  Widget wrap(BuildContext context, Widget child) =>
      _Bridge(appTheme: appTheme, child: child);
}
