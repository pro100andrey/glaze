// dart format width=80
// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, unused_element

part of 'token_styles.dart';

// **************************************************************************
// ThemeGenGenerator
// **************************************************************************

mixin _$GlazeTokenStyles {
  bool get canMerge => true;

  static GlazeTokenStyles? lerp(
    GlazeTokenStyles? a,
    GlazeTokenStyles? b,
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

    return GlazeTokenStyles(
      plain: TextStyle.lerp(a.plain, b.plain, t),
      keyword: TextStyle.lerp(a.keyword, b.keyword, t),
      type: TextStyle.lerp(a.type, b.type, t),
      function: TextStyle.lerp(a.function, b.function, t),
      variable: TextStyle.lerp(a.variable, b.variable, t),
      constant: TextStyle.lerp(a.constant, b.constant, t),
      string: TextStyle.lerp(a.string, b.string, t),
      escape: TextStyle.lerp(a.escape, b.escape, t),
      interpolation: TextStyle.lerp(a.interpolation, b.interpolation, t),
      number: TextStyle.lerp(a.number, b.number, t),
      comment: TextStyle.lerp(a.comment, b.comment, t),
      docComment: TextStyle.lerp(a.docComment, b.docComment, t),
      annotation: TextStyle.lerp(a.annotation, b.annotation, t),
      key: TextStyle.lerp(a.key, b.key, t),
      punctuation: TextStyle.lerp(a.punctuation, b.punctuation, t),
      operatorStyle: TextStyle.lerp(a.operatorStyle, b.operatorStyle, t),
      inserted: TextStyle.lerp(a.inserted, b.inserted, t),
      deleted: TextStyle.lerp(a.deleted, b.deleted, t),
      heading: TextStyle.lerp(a.heading, b.heading, t),
      tag: TextStyle.lerp(a.tag, b.tag, t),
      attribute: TextStyle.lerp(a.attribute, b.attribute, t),
      property: TextStyle.lerp(a.property, b.property, t),
      namespace: TextStyle.lerp(a.namespace, b.namespace, t),
      selector: TextStyle.lerp(a.selector, b.selector, t),
      regex: TextStyle.lerp(a.regex, b.regex, t),
      macro: TextStyle.lerp(a.macro, b.macro, t),
      markupHeading: TextStyle.lerp(a.markupHeading, b.markupHeading, t),
      markupBold: TextStyle.lerp(a.markupBold, b.markupBold, t),
      markupItalic: TextStyle.lerp(a.markupItalic, b.markupItalic, t),
      markupLink: TextStyle.lerp(a.markupLink, b.markupLink, t),
      markupCode: TextStyle.lerp(a.markupCode, b.markupCode, t),
    );
  }

  GlazeTokenStyles copyWith({
    TextStyle? plain,
    TextStyle? keyword,
    TextStyle? type,
    TextStyle? function,
    TextStyle? variable,
    TextStyle? constant,
    TextStyle? string,
    TextStyle? escape,
    TextStyle? interpolation,
    TextStyle? number,
    TextStyle? comment,
    TextStyle? docComment,
    TextStyle? annotation,
    TextStyle? key,
    TextStyle? punctuation,
    TextStyle? operatorStyle,
    TextStyle? inserted,
    TextStyle? deleted,
    TextStyle? heading,
    TextStyle? tag,
    TextStyle? attribute,
    TextStyle? property,
    TextStyle? namespace,
    TextStyle? selector,
    TextStyle? regex,
    TextStyle? macro,
    TextStyle? markupHeading,
    TextStyle? markupBold,
    TextStyle? markupItalic,
    TextStyle? markupLink,
    TextStyle? markupCode,
  }) {
    final _this = (this as GlazeTokenStyles);

    return GlazeTokenStyles(
      plain: plain ?? _this.plain,
      keyword: keyword ?? _this.keyword,
      type: type ?? _this.type,
      function: function ?? _this.function,
      variable: variable ?? _this.variable,
      constant: constant ?? _this.constant,
      string: string ?? _this.string,
      escape: escape ?? _this.escape,
      interpolation: interpolation ?? _this.interpolation,
      number: number ?? _this.number,
      comment: comment ?? _this.comment,
      docComment: docComment ?? _this.docComment,
      annotation: annotation ?? _this.annotation,
      key: key ?? _this.key,
      punctuation: punctuation ?? _this.punctuation,
      operatorStyle: operatorStyle ?? _this.operatorStyle,
      inserted: inserted ?? _this.inserted,
      deleted: deleted ?? _this.deleted,
      heading: heading ?? _this.heading,
      tag: tag ?? _this.tag,
      attribute: attribute ?? _this.attribute,
      property: property ?? _this.property,
      namespace: namespace ?? _this.namespace,
      selector: selector ?? _this.selector,
      regex: regex ?? _this.regex,
      macro: macro ?? _this.macro,
      markupHeading: markupHeading ?? _this.markupHeading,
      markupBold: markupBold ?? _this.markupBold,
      markupItalic: markupItalic ?? _this.markupItalic,
      markupLink: markupLink ?? _this.markupLink,
      markupCode: markupCode ?? _this.markupCode,
    );
  }

  GlazeTokenStyles merge(GlazeTokenStyles? other) {
    final _this = (this as GlazeTokenStyles);

    if (other == null || identical(_this, other)) {
      return _this;
    }

    if (!other.canMerge) {
      return other;
    }

    return copyWith(
      plain: _this.plain?.merge(other.plain) ?? other.plain,
      keyword: _this.keyword?.merge(other.keyword) ?? other.keyword,
      type: _this.type?.merge(other.type) ?? other.type,
      function: _this.function?.merge(other.function) ?? other.function,
      variable: _this.variable?.merge(other.variable) ?? other.variable,
      constant: _this.constant?.merge(other.constant) ?? other.constant,
      string: _this.string?.merge(other.string) ?? other.string,
      escape: _this.escape?.merge(other.escape) ?? other.escape,
      interpolation:
          _this.interpolation?.merge(other.interpolation) ??
          other.interpolation,
      number: _this.number?.merge(other.number) ?? other.number,
      comment: _this.comment?.merge(other.comment) ?? other.comment,
      docComment: _this.docComment?.merge(other.docComment) ?? other.docComment,
      annotation: _this.annotation?.merge(other.annotation) ?? other.annotation,
      key: _this.key?.merge(other.key) ?? other.key,
      punctuation:
          _this.punctuation?.merge(other.punctuation) ?? other.punctuation,
      operatorStyle:
          _this.operatorStyle?.merge(other.operatorStyle) ??
          other.operatorStyle,
      inserted: _this.inserted?.merge(other.inserted) ?? other.inserted,
      deleted: _this.deleted?.merge(other.deleted) ?? other.deleted,
      heading: _this.heading?.merge(other.heading) ?? other.heading,
      tag: _this.tag?.merge(other.tag) ?? other.tag,
      attribute: _this.attribute?.merge(other.attribute) ?? other.attribute,
      property: _this.property?.merge(other.property) ?? other.property,
      namespace: _this.namespace?.merge(other.namespace) ?? other.namespace,
      selector: _this.selector?.merge(other.selector) ?? other.selector,
      regex: _this.regex?.merge(other.regex) ?? other.regex,
      macro: _this.macro?.merge(other.macro) ?? other.macro,
      markupHeading:
          _this.markupHeading?.merge(other.markupHeading) ??
          other.markupHeading,
      markupBold: _this.markupBold?.merge(other.markupBold) ?? other.markupBold,
      markupItalic:
          _this.markupItalic?.merge(other.markupItalic) ?? other.markupItalic,
      markupLink: _this.markupLink?.merge(other.markupLink) ?? other.markupLink,
      markupCode: _this.markupCode?.merge(other.markupCode) ?? other.markupCode,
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

    final _this = (this as GlazeTokenStyles);
    final _other = (other as GlazeTokenStyles);

    return _other.plain == _this.plain &&
        _other.keyword == _this.keyword &&
        _other.type == _this.type &&
        _other.function == _this.function &&
        _other.variable == _this.variable &&
        _other.constant == _this.constant &&
        _other.string == _this.string &&
        _other.escape == _this.escape &&
        _other.interpolation == _this.interpolation &&
        _other.number == _this.number &&
        _other.comment == _this.comment &&
        _other.docComment == _this.docComment &&
        _other.annotation == _this.annotation &&
        _other.key == _this.key &&
        _other.punctuation == _this.punctuation &&
        _other.operatorStyle == _this.operatorStyle &&
        _other.inserted == _this.inserted &&
        _other.deleted == _this.deleted &&
        _other.heading == _this.heading &&
        _other.tag == _this.tag &&
        _other.attribute == _this.attribute &&
        _other.property == _this.property &&
        _other.namespace == _this.namespace &&
        _other.selector == _this.selector &&
        _other.regex == _this.regex &&
        _other.macro == _this.macro &&
        _other.markupHeading == _this.markupHeading &&
        _other.markupBold == _this.markupBold &&
        _other.markupItalic == _this.markupItalic &&
        _other.markupLink == _this.markupLink &&
        _other.markupCode == _this.markupCode;
  }

  @override
  int get hashCode {
    final _this = (this as GlazeTokenStyles);

    return Object.hashAll([
      runtimeType,
      _this.plain,
      _this.keyword,
      _this.type,
      _this.function,
      _this.variable,
      _this.constant,
      _this.string,
      _this.escape,
      _this.interpolation,
      _this.number,
      _this.comment,
      _this.docComment,
      _this.annotation,
      _this.key,
      _this.punctuation,
      _this.operatorStyle,
      _this.inserted,
      _this.deleted,
      _this.heading,
      _this.tag,
      _this.attribute,
      _this.property,
      _this.namespace,
      _this.selector,
      _this.regex,
      _this.macro,
      _this.markupHeading,
      _this.markupBold,
      _this.markupItalic,
      _this.markupLink,
      _this.markupCode,
    ]);
  }
}
