/// Per-[TokenKind] syntax style overrides generated with
/// `theme_extensions_builder`.
library;

import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';
import 'package:theme_extensions_builder_annotation/theme_extensions_builder_annotation.dart';

part 'token_styles.g.theme.dart';

/// Style overrides mapped to every [TokenKind] exposed by `glaze`.
///
/// Leaving [plain] (or any field) `null` lets spans inherit the base
/// [TextStyle] from `GlazeThemeData.textStyle` without duplicating font fields.
/// Use [toTable] to convert into an O(1) array-backed [TokenTable] before
/// rendering loops.
@ThemeGen()
class GlazeTokenStyles with _$GlazeTokenStyles {
  /// Creates syntax styles for every [TokenKind].
  const GlazeTokenStyles({
    this.plain,
    this.keyword,
    this.type,
    this.function,
    this.variable,
    this.constant,
    this.string,
    this.escape,
    this.interpolation,
    this.number,
    this.comment,
    this.docComment,
    this.annotation,
    this.key,
    this.punctuation,
    this.operatorStyle,
    this.inserted,
    this.deleted,
    this.heading,
    this.tag,
    this.attribute,
    this.property,
    this.namespace,
    this.selector,
    this.regex,
    this.macro,
    this.markupHeading,
    this.markupBold,
    this.markupItalic,
    this.markupLink,
    this.markupCode,
  });

  /// Derives a cohesive style set for all 31 [TokenKind]s from a compact
  /// semantic palette, with optional per-kind [overrides].
  factory GlazeTokenStyles.fromPalette({
    required Color keyword,
    required Color type,
    required Color function,
    required Color string,
    required Color number,
    required Color comment,
    required Color operatorColor,
    required Color property,
    required Color annotation,
    required Color accent,
    Color? constant,
    Color? variable,
    Color? punctuation,
    Color? inserted,
    Color? deleted,
    Color? docComment,
    Color? escape,
    Color? regex,
    bool italicComments = false,
    Map<TokenKind, TextStyle?> overrides = const {},
  }) {
    final commentStyle = italicComments ? FontStyle.italic : null;
    final base = GlazeTokenStyles(
      keyword: TextStyle(color: keyword),
      type: TextStyle(color: type),
      function: TextStyle(color: function),
      variable: TextStyle(color: variable ?? property),
      constant: TextStyle(color: constant ?? number),
      string: TextStyle(color: string),
      escape: TextStyle(color: escape ?? accent),
      interpolation: TextStyle(color: accent),
      number: TextStyle(color: number),
      comment: TextStyle(color: comment, fontStyle: commentStyle),
      docComment: TextStyle(
        color: docComment ?? comment,
        fontStyle: commentStyle,
      ),
      annotation: TextStyle(color: annotation),
      key: TextStyle(color: property),
      punctuation: punctuation == null ? null : TextStyle(color: punctuation),
      operatorStyle: TextStyle(color: operatorColor),
      inserted: TextStyle(color: inserted ?? string),
      deleted: TextStyle(color: deleted ?? keyword),
      heading: TextStyle(color: accent, fontWeight: FontWeight.w600),
      tag: TextStyle(color: keyword),
      attribute: TextStyle(color: annotation),
      property: TextStyle(color: property),
      namespace: TextStyle(color: type),
      selector: TextStyle(color: function),
      regex: TextStyle(color: regex ?? accent),
      macro: TextStyle(color: annotation),
      markupHeading: TextStyle(color: accent, fontWeight: FontWeight.w600),
      markupBold: const TextStyle(fontWeight: FontWeight.w700),
      markupItalic: const TextStyle(fontStyle: FontStyle.italic),
      markupLink: TextStyle(color: function),
      markupCode: TextStyle(color: string),
    );
    if (overrides.isEmpty) {
      return base;
    }
    return base.copyWith(
      plain: overrides[TokenKind.plain],
      keyword: overrides[TokenKind.keyword],
      type: overrides[TokenKind.type],
      function: overrides[TokenKind.function],
      variable: overrides[TokenKind.variable],
      constant: overrides[TokenKind.constant],
      string: overrides[TokenKind.string],
      escape: overrides[TokenKind.escape],
      interpolation: overrides[TokenKind.interpolation],
      number: overrides[TokenKind.number],
      comment: overrides[TokenKind.comment],
      docComment: overrides[TokenKind.docComment],
      annotation: overrides[TokenKind.annotation],
      key: overrides[TokenKind.key],
      punctuation: overrides[TokenKind.punctuation],
      operatorStyle: overrides[TokenKind.operator],
      inserted: overrides[TokenKind.inserted],
      deleted: overrides[TokenKind.deleted],
      heading: overrides[TokenKind.heading],
      tag: overrides[TokenKind.tag],
      attribute: overrides[TokenKind.attribute],
      property: overrides[TokenKind.property],
      namespace: overrides[TokenKind.namespace],
      selector: overrides[TokenKind.selector],
      regex: overrides[TokenKind.regex],
      macro: overrides[TokenKind.macro],
      markupHeading: overrides[TokenKind.markupHeading],
      markupBold: overrides[TokenKind.markupBold],
      markupItalic: overrides[TokenKind.markupItalic],
      markupLink: overrides[TokenKind.markupLink],
      markupCode: overrides[TokenKind.markupCode],
    );
  }

  /// Style for [TokenKind.plain].
  final TextStyle? plain;

  /// Style for [TokenKind.keyword].
  final TextStyle? keyword;

  /// Style for [TokenKind.type].
  final TextStyle? type;

  /// Style for [TokenKind.function].
  final TextStyle? function;

  /// Style for [TokenKind.variable].
  final TextStyle? variable;

  /// Style for [TokenKind.constant].
  final TextStyle? constant;

  /// Style for [TokenKind.string].
  final TextStyle? string;

  /// Style for [TokenKind.escape].
  final TextStyle? escape;

  /// Style for [TokenKind.interpolation].
  final TextStyle? interpolation;

  /// Style for [TokenKind.number].
  final TextStyle? number;

  /// Style for [TokenKind.comment].
  final TextStyle? comment;

  /// Style for [TokenKind.docComment].
  final TextStyle? docComment;

  /// Style for [TokenKind.annotation].
  final TextStyle? annotation;

  /// Style for [TokenKind.key].
  final TextStyle? key;

  /// Style for [TokenKind.punctuation].
  final TextStyle? punctuation;

  /// Style for [TokenKind.operator].
  final TextStyle? operatorStyle;

  /// Style for [TokenKind.inserted].
  final TextStyle? inserted;

  /// Style for [TokenKind.deleted].
  final TextStyle? deleted;

  /// Style for [TokenKind.heading].
  final TextStyle? heading;

  /// Style for [TokenKind.tag].
  final TextStyle? tag;

  /// Style for [TokenKind.attribute].
  final TextStyle? attribute;

  /// Style for [TokenKind.property].
  final TextStyle? property;

  /// Style for [TokenKind.namespace].
  final TextStyle? namespace;

  /// Style for [TokenKind.selector].
  final TextStyle? selector;

  /// Style for [TokenKind.regex].
  final TextStyle? regex;

  /// Style for [TokenKind.macro].
  final TextStyle? macro;

  /// Style for [TokenKind.markupHeading].
  final TextStyle? markupHeading;

  /// Style for [TokenKind.markupBold].
  final TextStyle? markupBold;

  /// Style for [TokenKind.markupItalic].
  final TextStyle? markupItalic;

  /// Style for [TokenKind.markupLink].
  final TextStyle? markupLink;

  /// Style for [TokenKind.markupCode].
  final TextStyle? markupCode;

  /// Linearly interpolates between two [GlazeTokenStyles] instances.
  static GlazeTokenStyles? lerp(
    GlazeTokenStyles? a,
    GlazeTokenStyles? b,
    double t,
  ) => _$GlazeTokenStyles.lerp(a, b, t);

  /// Returns the style configured for [kind].
  TextStyle? styleFor(TokenKind kind) => switch (kind) {
    TokenKind.plain => plain,
    TokenKind.keyword => keyword,
    TokenKind.type => type,
    TokenKind.function => function,
    TokenKind.variable => variable,
    TokenKind.constant => constant,
    TokenKind.string => string,
    TokenKind.escape => escape,
    TokenKind.interpolation => interpolation,
    TokenKind.number => number,
    TokenKind.comment => comment,
    TokenKind.docComment => docComment,
    TokenKind.annotation => annotation,
    TokenKind.key => key,
    TokenKind.punctuation => punctuation,
    TokenKind.operator => operatorStyle,
    TokenKind.inserted => inserted,
    TokenKind.deleted => deleted,
    TokenKind.heading => heading,
    TokenKind.tag => tag,
    TokenKind.attribute => attribute,
    TokenKind.property => property,
    TokenKind.namespace => namespace,
    TokenKind.selector => selector,
    TokenKind.regex => regex,
    TokenKind.macro => macro,
    TokenKind.markupHeading => markupHeading,
    TokenKind.markupBold => markupBold,
    TokenKind.markupItalic => markupItalic,
    TokenKind.markupLink => markupLink,
    TokenKind.markupCode => markupCode,
  };

  static final _tableCache = Expando<TokenTable<TextStyle?>>(
    'GlazeTokenStyles.toTable',
  );

  /// Materializes an O(1) array-indexed [TokenTable] covering every
  /// [TokenKind], cached per instance via an [Expando].
  TokenTable<TextStyle?> toTable() =>
      _tableCache[this] ??= TokenTable<TextStyle?>.generate(styleFor);
}
