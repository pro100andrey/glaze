/// What makes the text of a code view selectable: [GlazeSelectionScope].
library;

import 'package:flutter/widgets.dart';

/// Builds the region around [child] in which a pointer selects text.
typedef GlazeSelectionRegionBuilder = Widget Function(
  BuildContext context,
  Widget child,
);

/// Tells every `GlazeCodeView` below which region to select its text in.
///
/// `package:flutter/widgets.dart` has no selection handles and no menu, so a
/// view alone has none: a pointer selects, and the keys of the platform copy.
/// The region of a design library adds both. `GlazeMaterial` of
/// `glaze_material` sets that of `material_ui`; the one of
/// `package:flutter/material.dart` is set so:
///
/// ```dart
/// GlazeSelectionScope(
///   builder: (context, child) => SelectionArea(child: child),
///   child: child,
/// )
/// ```
class GlazeSelectionScope extends InheritedTheme {
  /// Creates a scope whose views select in what [builder] returns.
  const GlazeSelectionScope({
    required this.builder,
    required super.child,
    super.key,
  });

  /// Builds the region of a view, with the context of the view.
  ///
  /// The region has to contain the child it is given. Most of them need an
  /// [Overlay] above; [plainRegion] does without. A region of another type
  /// than before starts the view anew, at its first line.
  final GlazeSelectionRegionBuilder builder;

  /// The builder of the nearest scope, or [plainRegion] without one.
  static GlazeSelectionRegionBuilder of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<GlazeSelectionScope>()
          ?.builder ??
      plainRegion;

  /// The region of a view without a scope: no handles and no menu.
  ///
  /// Without an [Overlay] above, it is [child] alone, which cannot be selected.
  static Widget plainRegion(BuildContext context, Widget child) =>
      Overlay.maybeOf(context) == null
      ? child
      : SelectableRegion(
          selectionControls: emptyTextSelectionControls,
          child: child,
        );

  @override
  bool updateShouldNotify(GlazeSelectionScope oldWidget) =>
      builder != oldWidget.builder;

  @override
  Widget wrap(BuildContext context, Widget child) =>
      GlazeSelectionScope(builder: builder, child: child);
}
