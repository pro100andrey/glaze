/// A [GlazeThemeData] as CSS for the HTML of `package:glaze/html.dart`.
library;

import 'package:flutter/painting.dart';
import 'package:glaze/glaze.dart';
import 'package:glaze/html.dart';

import 'glaze_theme_data.dart';

/// The colors and text styles of a theme as CSS, so that a page shows code as
/// the widgets do. Rainbow brackets, sizes, and the theme's overlays have no
/// counterpart.
extension GlazeThemeCss on GlazeThemeData {
  /// A stylesheet for the classes that `writeHtml` gives with [classPrefix].
  ///
  /// The element with the class [codeClass] takes the foreground, background,
  /// and font family: `<pre class="glz">`. Rules for two themes on one page
  /// need two prefixes and two code classes.
  ///
  /// The result can be the content of a `<style>` element. Throws an
  /// [ArgumentError] for a [classPrefix] or a [codeClass] that
  /// [checkHtmlClassPrefix] refuses, and for an empty [codeClass].
  String toStylesheet({
    String classPrefix = defaultHtmlClassPrefix,
    String codeClass = 'glz',
  }) {
    checkHtmlClassPrefix(classPrefix);
    checkHtmlClassPrefix(codeClass);
    if (codeClass.isEmpty) {
      throw ArgumentError.value(codeClass, 'codeClass', 'must not be empty');
    }
    final table = tokens.toTable();
    final plain = table[TokenKind.plain];
    // Plain text has no span, so its style is that of the whole element, and
    // every other kind takes back what the element would hand down to it.
    final restore = plain == null
        ? null
        : TextStyle(
            color: plain.color == null ? null : textStyle.color,
            fontWeight: plain.fontWeight == null
                ? null
                : textStyle.fontWeight ?? FontWeight.normal,
            fontStyle: plain.fontStyle == null
                ? null
                : textStyle.fontStyle ?? FontStyle.normal,
          );
    final selectors = <String, List<String>>{};
    for (final kind in TokenKind.values) {
      if (kind == TokenKind.plain) {
        continue;
      }
      final style = table[kind];
      final declarations = _declarations(restore?.merge(style) ?? style);
      if (declarations.isNotEmpty) {
        (selectors[declarations] ??= []).add('.$classPrefix${kind.name}');
      }
    }
    final out = StringBuffer()
      ..write('.$codeClass { ${_base(textStyle.merge(plain))} }\n')
      // Browsers give `code` a font of its own.
      ..write('.$codeClass code { font-family:inherit }\n');
    for (final MapEntry(key: declarations, value: names) in selectors.entries) {
      out.write('${names.join(', ')} { $declarations }\n');
    }
    return out.toString();
  }

  /// The declarations for the element around inline styled code: foreground,
  /// background, and font family.
  ///
  /// It holds no `"`, `&`, `<`, or `>`, so it can stand in a `style` attribute
  /// as it is: `'<pre style="${theme.toBaseStyle()}">\n'`.
  String toBaseStyle() => _base(textStyle);

  /// The style of each [TokenKind] for `writeHtml`, empty for a kind that
  /// looks like the element around it. Build it once and keep it.
  TokenTable<String> toInlineStyles() {
    final table = tokens.toTable();
    return TokenTable<String>.generate((kind) => _declarations(table[kind]));
  }

  String _base(TextStyle style) {
    // The element has the background of the theme, not one of the text.
    final text = _declarations(
      TextStyle(
        color: style.color,
        fontWeight: style.fontWeight,
        fontStyle: style.fontStyle,
        decoration: style.decoration,
        decorationColor: style.decorationColor,
        decorationStyle: style.decorationStyle,
      ),
    );
    return [
      if (text.isNotEmpty) text,
      'background-color:${_color(backgroundColor)}',
      'font-family:${_families(style)}',
    ].join(';');
  }
}

/// What [style] sets, as CSS declarations joined by `;`.
String _declarations(TextStyle? style) {
  if (style == null) {
    return '';
  }
  final color = style.color;
  final background = style.backgroundColor;
  final weight = style.fontWeight;
  final slant = style.fontStyle;
  final decoration = style.decoration;
  final decorationColor = style.decorationColor;
  final line = style.decorationStyle;
  return [
    if (color != null) 'color:${_color(color)}',
    if (background != null) 'background-color:${_color(background)}',
    if (weight != null) 'font-weight:${weight.value}',
    if (slant != null)
      'font-style:${slant == FontStyle.italic ? 'italic' : 'normal'}',
    if (decoration != null) 'text-decoration-line:${_lines(decoration)}',
    if (decorationColor != null)
      'text-decoration-color:${_color(decorationColor)}',
    if (line != null) 'text-decoration-style:${line.name}',
  ].join(';');
}

String _lines(TextDecoration decoration) {
  final lines = [
    if (decoration.contains(TextDecoration.underline)) 'underline',
    if (decoration.contains(TextDecoration.overline)) 'overline',
    if (decoration.contains(TextDecoration.lineThrough)) 'line-through',
  ];
  return lines.isEmpty ? 'none' : lines.join(' ');
}

/// `#rrggbb`, or `#rrggbbaa` for a color that is not opaque.
String _color(Color color) {
  final argb = color.toARGB32();
  final alpha = argb >>> 24;
  final rgb = (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
  return alpha == 0xFF
      ? '#$rgb'
      : '#$rgb${alpha.toRadixString(16).padLeft(2, '0')}';
}

const _generic = {
  'serif',
  'sans-serif',
  'monospace',
  'cursive',
  'fantasy',
  'system-ui',
  'ui-serif',
  'ui-sans-serif',
  'ui-monospace',
  'ui-rounded',
};

/// The font family of [style] and its fallbacks, with `monospace` last unless
/// it is among them.
String _families(TextStyle style) {
  final names = [?style.fontFamily, ...?style.fontFamilyFallback];
  if (!names.contains('monospace')) {
    names.add('monospace');
  }
  return [
    for (final name in names)
      if (_generic.contains(name)) name else _quoted(name),
  ].join(',');
}

/// [name] as a CSS string. What could end the string, the rule, the `style`
/// element, or the attribute around it is written as its code.
String _quoted(String name) {
  final out = StringBuffer("'");
  for (var i = 0; i < name.length; i++) {
    final unit = name.codeUnitAt(i);
    if (unit < 0x20 ||
        unit == 0x7F ||
        unit == 0x22 ||
        unit == 0x26 ||
        unit == 0x27 ||
        unit == 0x3C ||
        unit == 0x3E ||
        unit == 0x5C) {
      out.write('\\${unit.toRadixString(16)} ');
    } else {
      out.writeCharCode(unit);
    }
  }
  out.write("'");
  return out.toString();
}
