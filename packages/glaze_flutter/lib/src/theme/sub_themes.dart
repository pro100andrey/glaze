/// Nested sub-themes for gutter, overlays, and framed code blocks.
library;

import 'package:flutter/widgets.dart';
import 'package:theme_extensions_builder_annotation/theme_extensions_builder_annotation.dart';

part 'sub_themes.g.theme.dart';

/// Styling for `GlazeGutter` line numbers and diff markers.
@ThemeGen()
class GlazeGutterTheme with _$GlazeGutterTheme {
  /// Creates a gutter theme.
  const GlazeGutterTheme({
    required this.textStyle,
    required this.activeTextStyle,
    required this.backgroundColor,
    required this.dividerColor,
    required this.addedColor,
    required this.deletedColor,
    this.minWidth = 36,
    this.markWidth = 14,
    this.horizontalPadding = 8,
  });

  /// Default style for line numbers.
  final TextStyle textStyle;

  /// Style for hovered or active line numbers.
  final TextStyle activeTextStyle;

  /// Gutter background fill color.
  final Color backgroundColor;

  /// Divider line color separating the gutter from code text.
  final Color dividerColor;

  /// Color used for `+` diff marker glyphs.
  final Color addedColor;

  /// Color used for `−` diff marker glyphs.
  final Color deletedColor;

  /// Minimum width of each line-number column.
  final double minWidth;

  /// Width reserved for optional diff marks (`+`/`−`).
  final double markWidth;

  /// Horizontal padding inside the gutter.
  final double horizontalPadding;

  /// Linearly interpolates between two gutter themes.
  static GlazeGutterTheme? lerp(
    GlazeGutterTheme? a,
    GlazeGutterTheme? b,
    double t,
  ) => _$GlazeGutterTheme.lerp(a, b, t);
}

/// Styling for selection, search matches, bracket pairs, and diff fills.
@ThemeGen()
class GlazeOverlayTheme with _$GlazeOverlayTheme {
  /// Creates an overlay theme.
  const GlazeOverlayTheme({
    required this.selectionColor,
    required this.activeLineColor,
    required this.searchMatchStyle,
    required this.activeSearchMatchStyle,
    required this.matchingBracketStyle,
    required this.unmatchedBracketStyle,
    required this.diffInsertedFill,
    required this.diffDeletedFill,
  });

  /// Background fill for selected text.
  final Color selectionColor;

  /// Background tint for the active/current line.
  final Color activeLineColor;

  /// Style overlay merged onto non-active search matches.
  final TextStyle searchMatchStyle;

  /// Style overlay merged onto the active search match.
  final TextStyle activeSearchMatchStyle;

  /// Style overlay merged onto matching bracket pairs.
  final TextStyle matchingBracketStyle;

  /// Style overlay merged onto unmatched brackets.
  final TextStyle unmatchedBracketStyle;

  /// Background fill for inserted diff lines.
  final Color diffInsertedFill;

  /// Background fill for deleted diff lines.
  final Color diffDeletedFill;

  /// Linearly interpolates between two overlay themes.
  static GlazeOverlayTheme? lerp(
    GlazeOverlayTheme? a,
    GlazeOverlayTheme? b,
    double t,
  ) => _$GlazeOverlayTheme.lerp(a, b, t);
}

/// Styling for `GlazeCodeBlock` framing and optional header chrome.
@ThemeGen()
class GlazeBlockTheme with _$GlazeBlockTheme {
  /// Creates a code block theme.
  const GlazeBlockTheme({
    required this.backgroundColor,
    required this.headerBackgroundColor,
    required this.borderColor,
    required this.borderRadius,
    required this.padding,
    required this.headerPadding,
    required this.headerTextStyle,
    required this.iconColor,
  });

  /// Card fill color behind the code body.
  final Color backgroundColor;

  /// Header strip background fill.
  final Color headerBackgroundColor;

  /// Border color framing the code block.
  final Color borderColor;

  /// Outer corner radius of the block card.
  final BorderRadius borderRadius;

  /// Inner padding around the scrollable code body.
  final EdgeInsets padding;

  /// Padding around the optional header strip.
  final EdgeInsets headerPadding;

  /// Text style for the language label and copy feedback text.
  final TextStyle headerTextStyle;

  /// Stroke color for header action icons.
  final Color iconColor;

  /// Linearly interpolates between two code block themes.
  static GlazeBlockTheme? lerp(
    GlazeBlockTheme? a,
    GlazeBlockTheme? b,
    double t,
  ) => _$GlazeBlockTheme.lerp(a, b, t);
}
