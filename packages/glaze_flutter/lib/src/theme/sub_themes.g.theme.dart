// dart format width=80
// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, unused_element

part of 'sub_themes.dart';

// **************************************************************************
// ThemeGenGenerator
// **************************************************************************

mixin _$GlazeGutterTheme {
  bool get canMerge => true;

  static GlazeGutterTheme? lerp(
    GlazeGutterTheme? a,
    GlazeGutterTheme? b,
    double t,
  ) {
    if (identical(a, b)) {
      return a;
    }

    if (a == null) {
      return t == 1.0 ? b : null;
    }

    if (b == null) {
      return t == 0.0 ? a : null;
    }

    return GlazeGutterTheme(
      textStyle: TextStyle.lerp(a.textStyle, b.textStyle, t)!,
      activeTextStyle: TextStyle.lerp(a.activeTextStyle, b.activeTextStyle, t)!,
      backgroundColor: Color.lerp(a.backgroundColor, b.backgroundColor, t)!,
      dividerColor: Color.lerp(a.dividerColor, b.dividerColor, t)!,
      addedColor: Color.lerp(a.addedColor, b.addedColor, t)!,
      deletedColor: Color.lerp(a.deletedColor, b.deletedColor, t)!,
      minWidth: lerpDouble$(a.minWidth, b.minWidth, t)!,
      markWidth: lerpDouble$(a.markWidth, b.markWidth, t)!,
      horizontalPadding: lerpDouble$(
        a.horizontalPadding,
        b.horizontalPadding,
        t,
      )!,
    );
  }

  GlazeGutterTheme copyWith({
    TextStyle? textStyle,
    TextStyle? activeTextStyle,
    Color? backgroundColor,
    Color? dividerColor,
    Color? addedColor,
    Color? deletedColor,
    double? minWidth,
    double? markWidth,
    double? horizontalPadding,
  }) {
    final _this = (this as GlazeGutterTheme);

    return GlazeGutterTheme(
      textStyle: textStyle ?? _this.textStyle,
      activeTextStyle: activeTextStyle ?? _this.activeTextStyle,
      backgroundColor: backgroundColor ?? _this.backgroundColor,
      dividerColor: dividerColor ?? _this.dividerColor,
      addedColor: addedColor ?? _this.addedColor,
      deletedColor: deletedColor ?? _this.deletedColor,
      minWidth: minWidth ?? _this.minWidth,
      markWidth: markWidth ?? _this.markWidth,
      horizontalPadding: horizontalPadding ?? _this.horizontalPadding,
    );
  }

  GlazeGutterTheme merge(GlazeGutterTheme? other) {
    final _this = (this as GlazeGutterTheme);

    if (other == null || identical(_this, other)) {
      return _this;
    }

    if (!other.canMerge) {
      return other;
    }

    return copyWith(
      textStyle: _this.textStyle.merge(other.textStyle),
      activeTextStyle: _this.activeTextStyle.merge(other.activeTextStyle),
      backgroundColor: other.backgroundColor,
      dividerColor: other.dividerColor,
      addedColor: other.addedColor,
      deletedColor: other.deletedColor,
      minWidth: other.minWidth,
      markWidth: other.markWidth,
      horizontalPadding: other.horizontalPadding,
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

    final _this = (this as GlazeGutterTheme);
    final _other = (other as GlazeGutterTheme);

    return _other.textStyle == _this.textStyle &&
        _other.activeTextStyle == _this.activeTextStyle &&
        _other.backgroundColor == _this.backgroundColor &&
        _other.dividerColor == _this.dividerColor &&
        _other.addedColor == _this.addedColor &&
        _other.deletedColor == _this.deletedColor &&
        _other.minWidth == _this.minWidth &&
        _other.markWidth == _this.markWidth &&
        _other.horizontalPadding == _this.horizontalPadding;
  }

  @override
  int get hashCode {
    final _this = (this as GlazeGutterTheme);

    return Object.hash(
      runtimeType,
      _this.textStyle,
      _this.activeTextStyle,
      _this.backgroundColor,
      _this.dividerColor,
      _this.addedColor,
      _this.deletedColor,
      _this.minWidth,
      _this.markWidth,
      _this.horizontalPadding,
    );
  }
}

mixin _$GlazeOverlayTheme {
  bool get canMerge => true;

  static GlazeOverlayTheme? lerp(
    GlazeOverlayTheme? a,
    GlazeOverlayTheme? b,
    double t,
  ) {
    if (identical(a, b)) {
      return a;
    }

    if (a == null) {
      return t == 1.0 ? b : null;
    }

    if (b == null) {
      return t == 0.0 ? a : null;
    }

    return GlazeOverlayTheme(
      selectionColor: Color.lerp(a.selectionColor, b.selectionColor, t)!,
      activeLineColor: Color.lerp(a.activeLineColor, b.activeLineColor, t)!,
      searchMatchStyle: TextStyle.lerp(
        a.searchMatchStyle,
        b.searchMatchStyle,
        t,
      )!,
      activeSearchMatchStyle: TextStyle.lerp(
        a.activeSearchMatchStyle,
        b.activeSearchMatchStyle,
        t,
      )!,
      matchingBracketStyle: TextStyle.lerp(
        a.matchingBracketStyle,
        b.matchingBracketStyle,
        t,
      )!,
      unmatchedBracketStyle: TextStyle.lerp(
        a.unmatchedBracketStyle,
        b.unmatchedBracketStyle,
        t,
      )!,
      diffInsertedFill: Color.lerp(a.diffInsertedFill, b.diffInsertedFill, t)!,
      diffDeletedFill: Color.lerp(a.diffDeletedFill, b.diffDeletedFill, t)!,
    );
  }

  GlazeOverlayTheme copyWith({
    Color? selectionColor,
    Color? activeLineColor,
    TextStyle? searchMatchStyle,
    TextStyle? activeSearchMatchStyle,
    TextStyle? matchingBracketStyle,
    TextStyle? unmatchedBracketStyle,
    Color? diffInsertedFill,
    Color? diffDeletedFill,
  }) {
    final _this = (this as GlazeOverlayTheme);

    return GlazeOverlayTheme(
      selectionColor: selectionColor ?? _this.selectionColor,
      activeLineColor: activeLineColor ?? _this.activeLineColor,
      searchMatchStyle: searchMatchStyle ?? _this.searchMatchStyle,
      activeSearchMatchStyle:
          activeSearchMatchStyle ?? _this.activeSearchMatchStyle,
      matchingBracketStyle: matchingBracketStyle ?? _this.matchingBracketStyle,
      unmatchedBracketStyle:
          unmatchedBracketStyle ?? _this.unmatchedBracketStyle,
      diffInsertedFill: diffInsertedFill ?? _this.diffInsertedFill,
      diffDeletedFill: diffDeletedFill ?? _this.diffDeletedFill,
    );
  }

  GlazeOverlayTheme merge(GlazeOverlayTheme? other) {
    final _this = (this as GlazeOverlayTheme);

    if (other == null || identical(_this, other)) {
      return _this;
    }

    if (!other.canMerge) {
      return other;
    }

    return copyWith(
      selectionColor: other.selectionColor,
      activeLineColor: other.activeLineColor,
      searchMatchStyle: _this.searchMatchStyle.merge(other.searchMatchStyle),
      activeSearchMatchStyle: _this.activeSearchMatchStyle.merge(
        other.activeSearchMatchStyle,
      ),
      matchingBracketStyle: _this.matchingBracketStyle.merge(
        other.matchingBracketStyle,
      ),
      unmatchedBracketStyle: _this.unmatchedBracketStyle.merge(
        other.unmatchedBracketStyle,
      ),
      diffInsertedFill: other.diffInsertedFill,
      diffDeletedFill: other.diffDeletedFill,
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

    final _this = (this as GlazeOverlayTheme);
    final _other = (other as GlazeOverlayTheme);

    return _other.selectionColor == _this.selectionColor &&
        _other.activeLineColor == _this.activeLineColor &&
        _other.searchMatchStyle == _this.searchMatchStyle &&
        _other.activeSearchMatchStyle == _this.activeSearchMatchStyle &&
        _other.matchingBracketStyle == _this.matchingBracketStyle &&
        _other.unmatchedBracketStyle == _this.unmatchedBracketStyle &&
        _other.diffInsertedFill == _this.diffInsertedFill &&
        _other.diffDeletedFill == _this.diffDeletedFill;
  }

  @override
  int get hashCode {
    final _this = (this as GlazeOverlayTheme);

    return Object.hash(
      runtimeType,
      _this.selectionColor,
      _this.activeLineColor,
      _this.searchMatchStyle,
      _this.activeSearchMatchStyle,
      _this.matchingBracketStyle,
      _this.unmatchedBracketStyle,
      _this.diffInsertedFill,
      _this.diffDeletedFill,
    );
  }
}

mixin _$GlazeBlockTheme {
  bool get canMerge => true;

  static GlazeBlockTheme? lerp(
    GlazeBlockTheme? a,
    GlazeBlockTheme? b,
    double t,
  ) {
    if (identical(a, b)) {
      return a;
    }

    if (a == null) {
      return t == 1.0 ? b : null;
    }

    if (b == null) {
      return t == 0.0 ? a : null;
    }

    return GlazeBlockTheme(
      backgroundColor: Color.lerp(a.backgroundColor, b.backgroundColor, t)!,
      headerBackgroundColor: Color.lerp(
        a.headerBackgroundColor,
        b.headerBackgroundColor,
        t,
      )!,
      borderColor: Color.lerp(a.borderColor, b.borderColor, t)!,
      borderRadius: BorderRadius.lerp(a.borderRadius, b.borderRadius, t)!,
      padding: EdgeInsets.lerp(a.padding, b.padding, t)!,
      headerPadding: EdgeInsets.lerp(a.headerPadding, b.headerPadding, t)!,
      headerTextStyle: TextStyle.lerp(a.headerTextStyle, b.headerTextStyle, t)!,
      iconColor: Color.lerp(a.iconColor, b.iconColor, t)!,
    );
  }

  GlazeBlockTheme copyWith({
    Color? backgroundColor,
    Color? headerBackgroundColor,
    Color? borderColor,
    BorderRadius? borderRadius,
    EdgeInsets? padding,
    EdgeInsets? headerPadding,
    TextStyle? headerTextStyle,
    Color? iconColor,
  }) {
    final _this = (this as GlazeBlockTheme);

    return GlazeBlockTheme(
      backgroundColor: backgroundColor ?? _this.backgroundColor,
      headerBackgroundColor:
          headerBackgroundColor ?? _this.headerBackgroundColor,
      borderColor: borderColor ?? _this.borderColor,
      borderRadius: borderRadius ?? _this.borderRadius,
      padding: padding ?? _this.padding,
      headerPadding: headerPadding ?? _this.headerPadding,
      headerTextStyle: headerTextStyle ?? _this.headerTextStyle,
      iconColor: iconColor ?? _this.iconColor,
    );
  }

  GlazeBlockTheme merge(GlazeBlockTheme? other) {
    final _this = (this as GlazeBlockTheme);

    if (other == null || identical(_this, other)) {
      return _this;
    }

    if (!other.canMerge) {
      return other;
    }

    return copyWith(
      backgroundColor: other.backgroundColor,
      headerBackgroundColor: other.headerBackgroundColor,
      borderColor: other.borderColor,
      borderRadius: other.borderRadius,
      padding: other.padding,
      headerPadding: other.headerPadding,
      headerTextStyle: _this.headerTextStyle.merge(other.headerTextStyle),
      iconColor: other.iconColor,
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

    final _this = (this as GlazeBlockTheme);
    final _other = (other as GlazeBlockTheme);

    return _other.backgroundColor == _this.backgroundColor &&
        _other.headerBackgroundColor == _this.headerBackgroundColor &&
        _other.borderColor == _this.borderColor &&
        _other.borderRadius == _this.borderRadius &&
        _other.padding == _this.padding &&
        _other.headerPadding == _this.headerPadding &&
        _other.headerTextStyle == _this.headerTextStyle &&
        _other.iconColor == _this.iconColor;
  }

  @override
  int get hashCode {
    final _this = (this as GlazeBlockTheme);

    return Object.hash(
      runtimeType,
      _this.backgroundColor,
      _this.headerBackgroundColor,
      _this.borderColor,
      _this.borderRadius,
      _this.padding,
      _this.headerPadding,
      _this.headerTextStyle,
      _this.iconColor,
    );
  }
}
