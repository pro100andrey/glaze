/// Root theme describing all colors, typography, and token styles used by
/// `glaze_flutter`.
library;

import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';
import 'package:theme_extensions_builder_annotation/theme_extensions_builder_annotation.dart';

import 'bracket_palette.dart';
import 'sub_themes.dart';
import 'token_styles.dart';

part 'glaze_theme_data.g.theme.dart';

/// Complete theme configuration for `glaze_flutter` widgets and span builders.
///
/// `GlazeTheme` hands it to the widgets below. An app of `material_ui` puts it
/// into its `ThemeData` with `GlazeThemeExtension` of `glaze_material`.
@ThemeGen()
class GlazeThemeData with _$GlazeThemeData {
  /// Creates a complete [GlazeThemeData].
  const GlazeThemeData({
    required this.brightness,
    required this.backgroundColor,
    required this.tokens,
    required this.gutter,
    required this.overlays,
    required this.block,
    this.textStyle = defaultTextStyle,
    this.rainbowBrackets,
  });

  /// Builds a consistent [GlazeThemeData] from an app's semantic palette.
  factory GlazeThemeData.fromPalette({
    required Brightness brightness,
    required Color background,
    required Color foreground,
    required Color muted,
    required Color border,
    required Color accent,
    required Color keyword,
    required Color type,
    required Color function,
    required Color string,
    required Color number,
    required Color comment,
    required Color operatorColor,
    required Color property,
    required Color annotation,
    Color? constant,
    Color? variable,
    Color? punctuation,
    Color? surface,
    Color? inserted,
    Color? deleted,
    TextStyle? textStyle,
    bool italicComments = false,
    GlazeBracketPalette? rainbowBrackets,
    Map<TokenKind, TextStyle?> tokenOverrides = const {},
  }) {
    final isDark = brightness == Brightness.dark;
    final baseStyle = (textStyle ?? defaultTextStyle).copyWith(
      color: foreground,
      letterSpacing: textStyle?.letterSpacing ?? 0,
    );
    final headerBg =
        surface ??
        Color.alphaBlend(
          (isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000))
              .withValues(alpha: 0.04),
          background,
        );
    final addColor = inserted ?? string;
    final delColor = deleted ?? keyword;

    return GlazeThemeData(
      brightness: brightness,
      backgroundColor: background,
      textStyle: baseStyle,
      tokens: GlazeTokenStyles.fromPalette(
        keyword: keyword,
        type: type,
        function: function,
        string: string,
        number: number,
        comment: comment,
        operatorColor: operatorColor,
        property: property,
        annotation: annotation,
        accent: accent,
        constant: constant,
        variable: variable,
        punctuation: punctuation,
        inserted: addColor,
        deleted: delColor,
        italicComments: italicComments,
        overrides: tokenOverrides,
      ),
      gutter: GlazeGutterTheme(
        textStyle: baseStyle.copyWith(
          color: muted,
          fontSize: (baseStyle.fontSize ?? 13) - 1,
        ),
        activeTextStyle: baseStyle.copyWith(
          color: foreground,
          fontSize: (baseStyle.fontSize ?? 13) - 1,
        ),
        backgroundColor: headerBg,
        dividerColor: border,
        addedColor: addColor,
        deletedColor: delColor,
      ),
      overlays: GlazeOverlayTheme(
        selectionColor: accent.withValues(alpha: isDark ? 0.28 : 0.20),
        activeLineColor:
            (isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000))
                .withValues(alpha: 0.05),
        searchMatchStyle: TextStyle(
          backgroundColor: accent.withValues(alpha: isDark ? 0.24 : 0.18),
        ),
        activeSearchMatchStyle: TextStyle(
          backgroundColor: accent.withValues(alpha: isDark ? 0.45 : 0.35),
        ),
        matchingBracketStyle: TextStyle(
          backgroundColor: accent.withValues(alpha: isDark ? 0.22 : 0.16),
          fontWeight: FontWeight.w600,
        ),
        unmatchedBracketStyle: TextStyle(
          color: delColor,
          decoration: TextDecoration.underline,
        ),
        diffInsertedFill: addColor.withValues(alpha: isDark ? 0.10 : 0.12),
        diffDeletedFill: delColor.withValues(alpha: isDark ? 0.10 : 0.12),
      ),
      block: GlazeBlockTheme(
        backgroundColor: background,
        headerBackgroundColor: headerBg,
        borderColor: border,
        borderRadius: const BorderRadius.all(Radius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        headerPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        headerTextStyle: TextStyle(
          color: muted,
          fontSize: 12,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
        ),
        iconColor: muted,
      ),
      rainbowBrackets: rainbowBrackets,
    );
  }

  /// Default monospace base style with `letterSpacing: 0` to prevent
  /// Material 3 `bodyMedium` tracking from inflating column widths.
  static const defaultTextStyle = TextStyle(
    fontFamily: 'monospace',
    fontSize: 13,
    height: 1.45,
    letterSpacing: 0,
  );

  /// Whether this theme targets dark or light surfaces.
  final Brightness brightness;

  /// Base code style inherited by plain and foreground-only token runs.
  final TextStyle textStyle;

  /// Code viewport background color.
  final Color backgroundColor;

  /// Syntax token styles covering every `TokenKind`.
  final GlazeTokenStyles tokens;

  /// Gutter line number and marker styling.
  final GlazeGutterTheme gutter;

  /// Selection, search match, bracket, and diff overlay styling.
  final GlazeOverlayTheme overlays;

  /// Framing and header styling for `GlazeCodeBlock`.
  final GlazeBlockTheme block;

  /// Optional palette enabling depth-based rainbow bracket coloring.
  final GlazeBracketPalette? rainbowBrackets;

  /// Returns a copy of this theme with the given values replaced. A `null`
  /// keeps the current value; see [withoutRainbowBrackets] to remove the
  /// palette.
  ///
  /// The code and the line numbers have their own styles. To change the font
  /// of a theme, change both:
  ///
  /// ```dart
  /// const base = GlazeThemes.oneDark;
  /// const font = TextStyle(fontFamily: 'JetBrains Mono', fontSize: 14);
  /// final theme = base.copyWith(
  ///   textStyle: base.textStyle.merge(font),
  ///   gutter: base.gutter.copyWith(
  ///     textStyle: base.gutter.textStyle.merge(font),
  ///     activeTextStyle: base.gutter.activeTextStyle.merge(font),
  ///   ),
  /// );
  /// ```
  @override
  GlazeThemeData copyWith({
    Brightness? brightness,
    TextStyle? textStyle,
    Color? backgroundColor,
    GlazeTokenStyles? tokens,
    GlazeGutterTheme? gutter,
    GlazeOverlayTheme? overlays,
    GlazeBlockTheme? block,
    GlazeBracketPalette? rainbowBrackets,
  }) => super.copyWith(
    brightness: brightness,
    textStyle: textStyle,
    backgroundColor: backgroundColor,
    tokens: tokens,
    gutter: gutter,
    overlays: overlays,
    block: block,
    rainbowBrackets: rainbowBrackets,
  );

  /// Linearly interpolates between two themes.
  static GlazeThemeData? lerp(
    GlazeThemeData? a,
    GlazeThemeData? b,
    double t,
  ) => _$GlazeThemeData.lerp(a, b, t);

  /// Returns a copy of this theme with [rainbowBrackets] replaced by
  /// [palette], allowing `null` to disable rainbow bracket coloring.
  GlazeThemeData withRainbowBrackets(GlazeBracketPalette? palette) =>
      GlazeThemeData(
        brightness: brightness,
        textStyle: textStyle,
        backgroundColor: backgroundColor,
        tokens: tokens,
        gutter: gutter,
        overlays: overlays,
        block: block,
        rainbowBrackets: palette,
      );

  /// Returns a copy of this theme with rainbow bracket coloring disabled.
  GlazeThemeData withoutRainbowBrackets() => withRainbowBrackets(null);
}
