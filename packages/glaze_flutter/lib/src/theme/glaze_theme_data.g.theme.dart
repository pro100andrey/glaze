// dart format width=80
// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, unused_element

part of 'glaze_theme_data.dart';

// **************************************************************************
// ThemeGenGenerator
// **************************************************************************

mixin _$GlazeThemeData {
  bool get canMerge => true;

  static GlazeThemeData? lerp(GlazeThemeData? a, GlazeThemeData? b, double t) {
    if (identical(a, b)) {
      return a;
    }

    if (a == null) {
      return t == 1.0 ? b : null;
    }

    if (b == null) {
      return t == 0.0 ? a : null;
    }

    return GlazeThemeData(
      brightness: t < 0.5 ? a.brightness : b.brightness,
      textStyle: TextStyle.lerp(a.textStyle, b.textStyle, t)!,
      backgroundColor: Color.lerp(a.backgroundColor, b.backgroundColor, t)!,
      tokens: GlazeTokenStyles.lerp(a.tokens, b.tokens, t)!,
      gutter: GlazeGutterTheme.lerp(a.gutter, b.gutter, t)!,
      overlays: GlazeOverlayTheme.lerp(a.overlays, b.overlays, t)!,
      block: GlazeBlockTheme.lerp(a.block, b.block, t)!,
      rainbowBrackets: GlazeBracketPalette.lerp(
        a.rainbowBrackets,
        b.rainbowBrackets,
        t,
      ),
    );
  }

  GlazeThemeData copyWith({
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

  GlazeThemeData merge(GlazeThemeData? other) {
    final _this = (this as GlazeThemeData);

    if (other == null || identical(_this, other)) {
      return _this;
    }

    if (!other.canMerge) {
      return other;
    }

    return copyWith(
      brightness: other.brightness,
      textStyle: _this.textStyle.merge(other.textStyle),
      backgroundColor: other.backgroundColor,
      tokens: _this.tokens.merge(other.tokens),
      gutter: _this.gutter.merge(other.gutter),
      overlays: _this.overlays.merge(other.overlays),
      block: _this.block.merge(other.block),
      rainbowBrackets: other.rainbowBrackets,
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
