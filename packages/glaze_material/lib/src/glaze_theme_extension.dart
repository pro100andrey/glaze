/// A glaze theme inside a Material theme: [GlazeThemeExtension].
library;

import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

/// Holds a [GlazeThemeData] in [ThemeData.extensions], for `GlazeMaterial`.
///
/// ```dart
/// ThemeData(
///   extensions: const [GlazeThemeExtension(GlazeThemes.githubLight)],
/// )
/// ```
@immutable
class GlazeThemeExtension extends ThemeExtension<GlazeThemeExtension> {
  /// Creates an extension that holds [data].
  const GlazeThemeExtension(this.data);

  /// The theme of the code widgets.
  final GlazeThemeData data;

  @override
  GlazeThemeExtension copyWith({GlazeThemeData? data}) =>
      GlazeThemeExtension(data ?? this.data);

  @override
  GlazeThemeExtension lerp(GlazeThemeExtension? other, double t) =>
      other == null
      ? this
      : GlazeThemeExtension(GlazeThemeData.lerp(data, other.data, t)!);

  @override
  bool operator ==(Object other) =>
      other is GlazeThemeExtension &&
      other.runtimeType == runtimeType &&
      other.data == data;

  @override
  int get hashCode => Object.hash(runtimeType, data);
}
