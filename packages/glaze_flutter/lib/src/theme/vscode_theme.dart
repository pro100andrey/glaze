/// Imports the text of a VS Code color theme as a `GlazeThemeData`.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import 'bracket_palette.dart';
import 'glaze_theme_data.dart';
import 'sub_themes.dart';
import 'token_styles.dart';

/// Builds a [GlazeThemeData] from the [text] of a VS Code color theme.
///
/// The text is JSON that may also hold line comments, block comments, trailing
/// commas, and a byte order mark. The function reads no files: each file that
/// the theme names, in `include` or as a string in `tokenColors`, is asked from
/// [resolveInclude]. The path it gets is relative to the folder of the theme in
/// [text]; a name in an included file is joined to the folder of that file.
///
/// Each [TokenKind] takes the style of the most specific `tokenColors` rule for
/// its TextMate scopes. Selectors with descendants, exclusions, or groups hold
/// for one language or place only and are skipped. `semanticTokenColors` is
/// ignored, and so is a value of the wrong type.
///
/// A color that the theme does not set is made from its foreground and
/// background. A fill that would hide the text is made weaker. The font is the
/// one of the presets.
///
/// Throws a [FormatException] if a file is not a JSON object, if a named file
/// is not given, includes itself, or is too deep, and if `tokenColors` names a
/// `.tmTheme`.
GlazeThemeData parseVsCodeTheme(
  String text, {
  String? Function(String path)? resolveInclude,
}) => (_ThemeSource(resolveInclude)..load(text, '')).build();

/// Returns [text] with its comments, trailing commas, and byte order mark
/// replaced by spaces, so that offsets and line numbers stay the same.
///
/// Returns [text] itself when there is nothing to replace.
@visibleForTesting
String cleanThemeJson(String text) {
  Uint16List? units;
  void blank(int at) {
    (units ??= Uint16List.fromList(text.codeUnits))[at] = 0x20;
  }

  final length = text.length;
  var i = 0;
  if (length > 0 && text.codeUnitAt(0) == 0xFEFF) {
    blank(0);
    i = 1;
  }
  // The last comma with nothing but space and comments after it.
  var comma = -1;
  var afterValue = false;
  for (; i < length; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
      continue;
    }
    if (c == 0x2F && i + 1 < length) {
      final next = text.codeUnitAt(i + 1);
      if (next == 0x2F) {
        for (; i < length; i++) {
          final u = text.codeUnitAt(i);
          if (u == 0x0A || u == 0x0D) {
            break;
          }
          blank(i);
        }
        continue;
      }
      if (next == 0x2A) {
        final close = text.indexOf('*/', i + 2);
        if (close < 0) {
          throw FormatException('Unterminated comment', text, i);
        }
        for (; i <= close + 1; i++) {
          final u = text.codeUnitAt(i);
          if (u != 0x0A && u != 0x0D) {
            blank(i);
          }
        }
        i--;
        continue;
      }
    }
    // `]` and `}`.
    if ((c == 0x5D || c == 0x7D) && comma >= 0) {
      blank(comma);
    }
    comma = -1;
    if (c == 0x2C) {
      if (afterValue) {
        comma = i;
      }
      afterValue = false;
    } else if (c == 0x22) {
      for (i++; i < length && text.codeUnitAt(i) != 0x22; i++) {
        if (text.codeUnitAt(i) == 0x5C) {
          i++;
        }
      }
      afterValue = true;
    } else {
      // Not after `[`, `{`, or `:`, where a comma is an error.
      afterValue = c != 0x5B && c != 0x7B && c != 0x3A;
    }
  }
  final changed = units;
  return changed == null ? text : String.fromCharCodes(changed);
}

const _bold = 1;
const _italic = 2;
const _underline = 4;
const _strikethrough = 8;

/// What the files of one theme say, the included ones first.
class _ThemeSource {
  _ThemeSource(this.resolve);

  final String? Function(String path)? resolve;

  final colors = <String, Color>{};

  /// Token colors and font styles by selector. A later rule replaces an
  /// earlier one.
  final foregrounds = <String, Color>{};
  final fontStyles = <String, int>{};

  Color? generalForeground;
  Color? generalBackground;
  String? type;

  static const _maxOpen = 32;

  /// The files being read, to find a cycle.
  final _open = <String>{};

  void load(String text, String path) {
    final theme = _decode(text, path);
    if (theme['include'] case final String include) {
      _loadFile(include, path);
    }
    // The older form of `tokenColors`.
    _addRules(theme['settings']);
    if (theme['colors'] case final Map<String, Object?> map) {
      for (final MapEntry(:key, :value) in map.entries) {
        final color = _color(value);
        if (color != null) {
          colors[key] = color;
        }
      }
    }
    final tokenColors = theme['tokenColors'];
    if (tokenColors is String) {
      _loadFile(tokenColors, path);
    } else {
      _addRules(tokenColors);
    }
    if (theme['type'] case final String value
        when const {'dark', 'light', 'hc', 'hcLight'}.contains(value)) {
      type = value;
    }
  }

  void _loadFile(String name, String from) {
    final parent = _normalize(from);
    final folder = parent.substring(0, parent.lastIndexOf('/') + 1);
    final nested = folder.isNotEmpty && !name.startsWith('/');
    final normal = _normalize(nested ? '$folder$name' : name);
    final path = nested ? normal : name;
    if (normal.toLowerCase().endsWith('.tmtheme')) {
      throw FormatException(
        'Cannot read $path: a .tmTheme file is not supported, only JSON',
      );
    }
    if (!_open.add(normal)) {
      throw FormatException('Theme files include each other: $path');
    }
    // The names of one file may differ at each level and never repeat.
    if (_open.length > _maxOpen) {
      throw FormatException('Theme files nest too deeply: $path');
    }
    final text = resolve?.call(path);
    if (text == null) {
      throw FormatException(
        'Cannot read the theme file $path: '
        '${resolve == null ? 'no resolver is given' : 'the resolver has none'}',
      );
    }
    load(text, path);
    _open.remove(normal);
  }

  static String _normalize(String path) {
    final parts = <String>[];
    for (final part in path.split('/')) {
      if (part == '.' || (part.isEmpty && parts.isNotEmpty)) {
        continue;
      }
      if (part == '..' &&
          parts.isNotEmpty &&
          parts.last != '..' &&
          parts.last.isNotEmpty) {
        parts.removeLast();
      } else {
        parts.add(part);
      }
    }
    return parts.join('/');
  }

  static Map<String, Object?> _decode(String text, String path) {
    final where = path.isEmpty ? '' : '$path: ';
    final Object? value;
    try {
      value = jsonDecode(cleanThemeJson(text));
    } on FormatException catch (e) {
      throw FormatException('$where${e.message}', text, e.offset);
    }
    if (value is! Map<String, Object?>) {
      throw FormatException('${where}A theme must be a JSON object');
    }
    return value;
  }

  void _addRules(Object? rules) {
    if (rules is! List<Object?>) {
      return;
    }
    for (final rule in rules) {
      if (rule is! Map<String, Object?>) {
        continue;
      }
      final settings = rule['settings'];
      if (settings is! Map<String, Object?>) {
        continue;
      }
      final foreground = _color(settings['foreground']);
      final scope = rule['scope'];
      if (scope == null) {
        generalForeground = foreground ?? generalForeground;
        generalBackground = _color(settings['background']) ?? generalBackground;
        continue;
      }
      final fontStyle = _fontStyle(settings['fontStyle']);
      for (final entry in scope is List<Object?> ? scope : [scope]) {
        if (entry is! String) {
          continue;
        }
        for (final selector in _selectors(entry)) {
          if (foreground != null) {
            foregrounds[selector] = foreground;
          }
          if (fontStyle != null) {
            fontStyles[selector] = fontStyle;
          }
        }
      }
    }
  }

  /// The selectors of a comma separated list that are a single scope name.
  static Iterable<String> _selectors(String list) sync* {
    var depth = 0;
    var start = 0;
    var simple = true;
    for (var i = 0; i <= list.length; i++) {
      final c = i < list.length ? list.codeUnitAt(i) : 0x2C;
      if (c == 0x28) {
        depth++;
        simple = false;
      } else if (c == 0x29) {
        depth--;
      } else if (c == 0x2C && (depth <= 0 || i == list.length)) {
        final selector = list.substring(start, i).trim();
        if (simple && _isScopeName(selector)) {
          yield selector;
        }
        start = i + 1;
        simple = true;
      }
    }
  }

  static bool _isScopeName(String selector) {
    if (selector.isEmpty || selector.startsWith('-')) {
      return false;
    }
    for (var i = 0; i < selector.length; i++) {
      // Space, tab, line breaks, `&`, `>`, `|`.
      if (const [0x20, 0x09, 0x0A, 0x0D, 0x26, 0x3E, 0x7C].contains(
        selector.codeUnitAt(i),
      )) {
        return false;
      }
    }
    return true;
  }

  static int? _fontStyle(Object? value) {
    if (value is! String) {
      return null;
    }
    var style = 0;
    for (final word in value.split(' ')) {
      style |= switch (word) {
        'bold' => _bold,
        'italic' => _italic,
        'underline' => _underline,
        'strikethrough' => _strikethrough,
        _ => 0,
      };
    }
    return style;
  }

  /// Reads `#RGB`, `#RGBA`, `#RRGGBB`, or `#RRGGBBAA`.
  static Color? _color(Object? value) {
    if (value is! String || !value.startsWith('#')) {
      return null;
    }
    final digits = value.length - 1;
    if (digits != 3 && digits != 4 && digits != 6 && digits != 8) {
      return null;
    }
    final short = digits < 6;
    var rgba = 0;
    for (var i = 1; i <= digits; i++) {
      final c = value.codeUnitAt(i);
      final lower = c | 0x20;
      final int digit;
      if (c >= 0x30 && c <= 0x39) {
        digit = c - 0x30;
      } else if (lower >= 0x61 && lower <= 0x66) {
        digit = lower - 0x57;
      } else {
        return null;
      }
      // Multiplication, because a shift is signed in JavaScript.
      rgba = short ? rgba * 256 + digit * 17 : rgba * 16 + digit;
    }
    if (digits == 3 || digits == 6) {
      rgba = rgba * 256 + 0xFF;
    }
    return Color.fromARGB(
      rgba % 256,
      rgba ~/ 0x1000000,
      rgba ~/ 0x10000 % 256,
      rgba ~/ 0x100 % 256,
    );
  }

  /// The value that the longest selector matching [scope] has in [rules].
  static T? _match<T>(Map<String, T> rules, String scope) {
    var selector = scope;
    while (true) {
      final value = rules[selector];
      if (value != null) {
        return value;
      }
      final dot = selector.lastIndexOf('.');
      if (dot < 0) {
        return null;
      }
      selector = selector.substring(0, dot);
    }
  }

  /// The style of the first scope of [kind] that a rule matches, else the
  /// style of a related kind.
  TextStyle? _styleOf(TokenKind kind) {
    for (final scope in _scopes(kind)) {
      final color = _match(foregrounds, scope);
      final style = _match(fontStyles, scope);
      if (color == null && style == null) {
        continue;
      }
      final bits = style ?? 0;
      final underline = bits & _underline != 0;
      final strikethrough = bits & _strikethrough != 0;
      return TextStyle(
        color: color,
        fontWeight: bits & _bold != 0 ? FontWeight.w700 : null,
        fontStyle: bits & _italic != 0 ? FontStyle.italic : null,
        decoration: underline && strikethrough
            ? TextDecoration.combine(const [
                TextDecoration.underline,
                TextDecoration.lineThrough,
              ])
            : underline
            ? TextDecoration.underline
            : strikethrough
            ? TextDecoration.lineThrough
            : null,
      );
    }
    final related = _related(kind);
    if (related != null) {
      return _styleOf(related);
    }
    return switch (kind) {
      TokenKind.markupBold => const TextStyle(fontWeight: FontWeight.w700),
      TokenKind.markupItalic => const TextStyle(fontStyle: FontStyle.italic),
      _ => null,
    };
  }

  /// TextMate scopes of [kind], the most fitting first.
  static List<String> _scopes(TokenKind kind) => switch (kind) {
    TokenKind.plain => const [],
    TokenKind.keyword => const [
      'keyword',
      'keyword.control',
      'storage.type',
      'storage',
    ],
    TokenKind.type => const [
      'entity.name.type',
      'support.type',
      'entity.name.class',
      'support.class',
      'storage.type',
    ],
    TokenKind.function => const [
      'entity.name.function',
      'support.function',
      'meta.function-call',
    ],
    TokenKind.variable => const [
      'variable.other.readwrite',
      'variable.other',
      'variable',
    ],
    TokenKind.constant => const [
      'constant.language',
      'support.constant',
      'variable.other.constant',
      'constant',
    ],
    TokenKind.string => const ['string.quoted.double', 'string'],
    TokenKind.escape => const [
      'constant.character.escape',
      'constant.character',
    ],
    TokenKind.interpolation => const [
      'punctuation.definition.template-expression',
      'punctuation.definition.interpolation',
      'punctuation.section.embedded',
    ],
    TokenKind.number => const ['constant.numeric'],
    TokenKind.comment => const ['comment', 'comment.line', 'comment.block'],
    TokenKind.docComment => const ['comment.block.documentation'],
    TokenKind.annotation => const [
      'storage.type.annotation',
      'entity.name.function.decorator',
      'meta.decorator',
      'meta.annotation',
    ],
    TokenKind.key => const [
      'support.type.property-name.json',
      'support.type.property-name',
      'entity.name.tag.yaml',
      'meta.object-literal.key',
    ],
    TokenKind.punctuation => const [
      'punctuation.separator',
      'punctuation.terminator',
      'meta.brace',
    ],
    TokenKind.operator => const ['keyword.operator'],
    TokenKind.inserted => const ['markup.inserted'],
    TokenKind.deleted => const ['markup.deleted'],
    TokenKind.heading => const ['meta.diff.header', 'entity.name.section'],
    TokenKind.tag => const ['entity.name.tag'],
    TokenKind.attribute => const ['entity.other.attribute-name'],
    TokenKind.property => const [
      'variable.other.property',
      'support.type.property-name',
      'meta.object-literal.key',
      'support.variable.property',
    ],
    TokenKind.namespace => const [
      'entity.name.namespace',
      'entity.name.type.namespace',
      'entity.name.module',
    ],
    TokenKind.selector => const [
      'entity.name.selector',
      'entity.other.attribute-name.class.css',
      'entity.name.tag.css',
      'meta.selector',
    ],
    TokenKind.regex => const ['string.regexp', 'constant.regexp'],
    TokenKind.macro => const [
      'keyword.control.directive',
      'meta.preprocessor',
      'entity.name.function.preprocessor',
    ],
    TokenKind.markupHeading => const ['markup.heading', 'entity.name.section'],
    TokenKind.markupBold => const ['markup.bold'],
    TokenKind.markupItalic => const ['markup.italic'],
    TokenKind.markupLink => const [
      'markup.underline.link',
      'string.other.link',
    ],
    TokenKind.markupCode => const [
      'markup.inline.raw',
      'markup.fenced_code',
      'markup.raw',
    ],
  };

  /// The kind whose style [kind] takes when no rule is for it. No chain of
  /// these comes back to its start.
  static TokenKind? _related(TokenKind kind) => switch (kind) {
    TokenKind.docComment => TokenKind.comment,
    TokenKind.escape ||
    TokenKind.regex ||
    TokenKind.markupLink ||
    TokenKind.markupCode => TokenKind.string,
    TokenKind.interpolation ||
    TokenKind.constant ||
    TokenKind.macro ||
    TokenKind.tag ||
    TokenKind.markupHeading => TokenKind.keyword,
    TokenKind.number => TokenKind.constant,
    TokenKind.annotation || TokenKind.namespace => TokenKind.type,
    TokenKind.key || TokenKind.attribute => TokenKind.property,
    TokenKind.property => TokenKind.variable,
    TokenKind.selector => TokenKind.tag,
    TokenKind.heading => TokenKind.markupHeading,
    TokenKind.plain ||
    TokenKind.keyword ||
    TokenKind.type ||
    TokenKind.function ||
    TokenKind.variable ||
    TokenKind.string ||
    TokenKind.comment ||
    TokenKind.punctuation ||
    TokenKind.operator ||
    TokenKind.inserted ||
    TokenKind.deleted ||
    TokenKind.markupBold ||
    TokenKind.markupItalic => null,
  };

  GlazeThemeData build() {
    final editorBackground = colors['editor.background'] ?? generalBackground;
    final editorForeground = colors['editor.foreground'] ?? generalForeground;
    final isDark = switch (type) {
      'dark' || 'hc' => true,
      'light' || 'hcLight' => false,
      _ => _looksDark(editorBackground, editorForeground),
    };
    final highContrast = type == 'hc' || type == 'hcLight';

    // The defaults of VS Code.
    final base = Color(
      !isDark
          ? 0xFFFFFFFF
          : highContrast
          ? 0xFF000000
          : 0xFF1E1E1E,
    );
    final background = editorBackground == null
        ? base
        : Color.alphaBlend(editorBackground, base);
    final foreground =
        editorForeground ??
        Color(
          isDark
              ? (highContrast ? 0xFFFFFFFF : 0xFFBBBBBB)
              : (highContrast ? 0xFF292929 : 0xFF333333),
        );
    final ink = Color.alphaBlend(foreground, background);

    Color mix(double amount) =>
        Color.alphaBlend(ink.withValues(alpha: amount), background);

    // [color], made weaker until the text on it can still be read.
    final leastContrast = math.min(4.5, _contrast(ink, background) * 0.6);
    Color fill(Color color) {
      var result = color;
      while (result.a > 0.02 &&
          _contrast(ink, Color.alphaBlend(result, background)) <
              leastContrast) {
        result = result.withValues(alpha: result.a * 0.85);
      }
      return result;
    }

    Color fillOf(String key, double amount) =>
        fill(colors[key] ?? ink.withValues(alpha: amount));

    final gutterBackground = Color.alphaBlend(
      colors['editorGutter.background'] ?? background,
      background,
    );
    final contrastBorder =
        colors['contrastBorder'] ??
        (highContrast ? Color(isDark ? 0xFF6FC3DF : 0xFF0F4A85) : null);
    final border =
        contrastBorder ??
        colors['editorGroup.border'] ??
        colors['editorWidget.border'] ??
        mix(0.18);
    final header = Color.alphaBlend(
      colors['editorGroupHeader.tabsBackground'] ?? mix(0.05),
      background,
    );
    final headerForeground = _readable(ink, header, 0.7, 4.5);

    final styles = <TokenKind, TextStyle?>{
      for (final kind in TokenKind.values) kind: _styleOf(kind),
    };
    final added =
        colors['editorGutter.addedBackground'] ??
        styles[TokenKind.inserted]?.color ??
        Color(isDark ? 0xFF81B88B : 0xFF587C0C);
    final deleted =
        colors['editorGutter.deletedBackground'] ??
        styles[TokenKind.deleted]?.color ??
        Color(isDark ? 0xFFC74E39 : 0xFFAD0707);
    final diffAlpha = isDark ? 0.10 : 0.12;

    final textStyle = GlazeThemeData.defaultTextStyle.copyWith(
      color: foreground,
    );
    final numberStyle = textStyle.copyWith(fontSize: 12);

    final brackets = <Color>[];
    for (var i = 1; i <= 6; i++) {
      final color = colors['editorBracketHighlight.foreground$i'];
      // A transparent color turns a depth off.
      if (color != null && color.a > 0) {
        brackets.add(color);
      }
    }
    final unexpected =
        colors['editorBracketHighlight.unexpectedBracket.foreground'] ??
        deleted;

    return GlazeThemeData(
      brightness: isDark ? Brightness.dark : Brightness.light,
      backgroundColor: background,
      textStyle: textStyle,
      tokens: GlazeTokenStyles(
        keyword: styles[TokenKind.keyword],
        type: styles[TokenKind.type],
        function: styles[TokenKind.function],
        variable: styles[TokenKind.variable],
        constant: styles[TokenKind.constant],
        string: styles[TokenKind.string],
        escape: styles[TokenKind.escape],
        interpolation: styles[TokenKind.interpolation],
        number: styles[TokenKind.number],
        comment: styles[TokenKind.comment],
        docComment: styles[TokenKind.docComment],
        annotation: styles[TokenKind.annotation],
        key: styles[TokenKind.key],
        punctuation: styles[TokenKind.punctuation],
        operatorStyle: styles[TokenKind.operator],
        inserted: styles[TokenKind.inserted],
        deleted: styles[TokenKind.deleted],
        heading: styles[TokenKind.heading],
        tag: styles[TokenKind.tag],
        attribute: styles[TokenKind.attribute],
        property: styles[TokenKind.property],
        namespace: styles[TokenKind.namespace],
        selector: styles[TokenKind.selector],
        regex: styles[TokenKind.regex],
        macro: styles[TokenKind.macro],
        markupHeading: styles[TokenKind.markupHeading],
        markupBold: styles[TokenKind.markupBold],
        markupItalic: styles[TokenKind.markupItalic],
        markupLink: styles[TokenKind.markupLink],
        markupCode: styles[TokenKind.markupCode],
      ),
      gutter: GlazeGutterTheme(
        textStyle: numberStyle.copyWith(
          color:
              colors['editorLineNumber.foreground'] ??
              _readable(ink, gutterBackground, 0.5, 3),
        ),
        activeTextStyle: numberStyle.copyWith(
          color:
              colors['editorLineNumber.activeForeground'] ??
              _readable(ink, gutterBackground, 1, 3),
        ),
        backgroundColor: gutterBackground,
        dividerColor: border,
        addedColor: added,
        deletedColor: deleted,
      ),
      overlays: GlazeOverlayTheme(
        selectionColor: fillOf('editor.selectionBackground', 0.18),
        activeLineColor: fillOf('editor.lineHighlightBackground', 0.06),
        searchMatchStyle: TextStyle(
          backgroundColor: fillOf('editor.findMatchHighlightBackground', 0.16),
        ),
        activeSearchMatchStyle: TextStyle(
          backgroundColor: fillOf('editor.findMatchBackground', 0.32),
        ),
        matchingBracketStyle: TextStyle(
          backgroundColor: fillOf('editorBracketMatch.background', 0.18),
          fontWeight: FontWeight.w600,
        ),
        unmatchedBracketStyle: TextStyle(
          color: unexpected,
          decoration: TextDecoration.underline,
        ),
        diffInsertedFill: fill(
          colors['diffEditor.insertedLineBackground'] ??
              colors['diffEditor.insertedTextBackground'] ??
              added.withValues(alpha: diffAlpha),
        ),
        diffDeletedFill: fill(
          colors['diffEditor.removedLineBackground'] ??
              colors['diffEditor.removedTextBackground'] ??
              deleted.withValues(alpha: diffAlpha),
        ),
      ),
      block: GlazeBlockTheme(
        backgroundColor: background,
        headerBackgroundColor: header,
        borderColor: border,
        borderRadius: const BorderRadius.all(Radius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        headerPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        headerTextStyle: TextStyle(
          color: headerForeground,
          fontSize: 12,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
        ),
        iconColor: headerForeground,
      ),
      rainbowBrackets: brackets.isEmpty
          ? null
          : GlazeBracketPalette(
              colors: List.unmodifiable(brackets),
              unmatchedColor: unexpected,
            ),
    );
  }

  /// Judges by the background, else by the text colors, which are light on a
  /// dark theme.
  bool _looksDark(Color? background, Color? foreground) {
    // Black and white text read equally well at this luminance.
    const middle = 0.179;
    if (background != null) {
      return background.computeLuminance() < middle;
    }
    if (foreground != null) {
      return foreground.computeLuminance() >= middle;
    }
    if (foregrounds.isEmpty) {
      return true;
    }
    var sum = 0.0;
    for (final color in foregrounds.values) {
      sum += color.computeLuminance();
    }
    return sum / foregrounds.length >= middle;
  }

  /// The contrast ratio of two opaque colors, as WCAG 2 defines it.
  static double _contrast(Color a, Color b) {
    final x = a.computeLuminance();
    final y = b.computeLuminance();
    return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
  }

  /// A color between [background] and [ink], at least [amount] of the way,
  /// with a contrast of [ratio] to [background]. Goes on to black or white
  /// when [ink] is too faint.
  static Color _readable(
    Color ink,
    Color background,
    double amount,
    double ratio,
  ) {
    for (var t = amount; t < 1; t += 0.05) {
      final color = Color.lerp(background, ink, t)!;
      if (_contrast(color, background) >= ratio) {
        return color;
      }
    }
    const black = Color(0xFF000000);
    const white = Color(0xFFFFFFFF);
    final end = _contrast(black, background) > _contrast(white, background)
        ? black
        : white;
    for (var t = 0.0; t < 1; t += 0.05) {
      final color = Color.lerp(ink, end, t)!;
      if (_contrast(color, background) >= ratio) {
        return color;
      }
    }
    return end;
  }
}
