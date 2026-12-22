// dart format width=80
// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, unused_element

part of 'glaze_theme_data.dart';

// **************************************************************************
// ThemeExtensionsGenerator
// **************************************************************************

mixin _$GlazeThemeData on ThemeExtension<GlazeThemeData> {
  @override
  ThemeExtension<GlazeThemeData> copyWith({
    Brightness? brightness,
    TextStyle? textStyle,
    Color? backgroundColor,
    GlazeTokenStyles? tokens,
    GlazeGutterTheme? gutter,
    GlazeOverlayTheme? overlays,
    GlazeBlockTheme? block,
    GlazeBracketPalette? rainbowBrackets,
  }) {
    final _this = (this as GlazeThemeData);

    return GlazeThemeData(
      brightness: brightness ?? _this.brightness,
      textStyle: textStyle ?? _this.textStyle,
      backgroundColor: backgroundColor ?? _this.backgroundColor,
      tokens: tokens ?? _this.tokens,
      gutter: gutter ?? _this.gutter,
      overlays: overlays ?? _this.overlays,
      block: block ?? _this.block,
      rainbowBrackets: rainbowBrackets ?? _this.rainbowBrackets,
    );
  }

  @override
  ThemeExtension<GlazeThemeData> lerp(
    ThemeExtension<GlazeThemeData>? other,
    double t,
  ) {
    if (other is! GlazeThemeData) {
      return this;
    }

    final _this = (this as GlazeThemeData);

    return GlazeThemeData(
      brightness: t < 0.5 ? _this.brightness : other.brightness,
      textStyle: TextStyle.lerp(_this.textStyle, other.textStyle, t)!,
      backgroundColor: Color.lerp(
        _this.backgroundColor,
        other.backgroundColor,
        t,
      )!,
      tokens: GlazeTokenStyles.lerp(_this.tokens, other.tokens, t)!,
      gutter: GlazeGutterTheme.lerp(_this.gutter, other.gutter, t)!,
      overlays: GlazeOverlayTheme.lerp(_this.overlays, other.overlays, t)!,
      block: GlazeBlockTheme.lerp(_this.block, other.block, t)!,
      rainbowBrackets: GlazeBracketPalette.lerp(
        _this.rainbowBrackets,
        other.rainbowBrackets,
        t,
      ),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }

    if (other.runtimeType != runtimeType) {
      return false;
    }

    final _this = (this as GlazeThemeData);
    final _other = (other as GlazeThemeData);

    return _other.brightness == _this.brightness &&
        _other.textStyle == _this.textStyle &&
        _other.backgroundColor == _this.backgroundColor &&
        _other.tokens == _this.tokens &&
        _other.gutter == _this.gutter &&
        _other.overlays == _this.overlays &&
        _other.block == _this.block &&
        _other.rainbowBrackets == _this.rainbowBrackets;
  }

  @override
  int get hashCode {
    final _this = (this as GlazeThemeData);

    return Object.hash(
      runtimeType,
      _this.brightness,
      _this.textStyle,
      _this.backgroundColor,
      _this.tokens,
      _this.gutter,
      _this.overlays,
      _this.block,
      _this.rainbowBrackets,
    );
  }
}
