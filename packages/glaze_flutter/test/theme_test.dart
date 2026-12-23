import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

/// Relative luminance as WCAG 2 defines it.
double _luminance(Color color) {
  double linear(double v) =>
      v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * linear(color.r) +
      0.7152 * linear(color.g) +
      0.0722 * linear(color.b);
}

double _contrast(Color a, Color b) {
  final x = _luminance(a);
  final y = _luminance(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// Every background code text can have: the fill of the row, then the
/// selection, then the background of the span, in the order they are painted.
Map<String, Color> _codeBackgrounds(GlazeThemeData theme) {
  final overlays = theme.overlays;
  final rows = <String, Color?>{
    'no row fill': null,
    'current line': overlays.activeLineColor,
    'inserted fill': overlays.diffInsertedFill,
    'deleted fill': overlays.diffDeletedFill,
  };
  final selections = <String, Color?>{
    'no selection': null,
    'selection': overlays.selectionColor,
  };
  final spans = <String, Color?>{
    'no span fill': null,
    'search match': overlays.searchMatchStyle.backgroundColor,
    'active match': overlays.activeSearchMatchStyle.backgroundColor,
    'matching bracket': overlays.matchingBracketStyle.backgroundColor,
  };
  Color over(Color? top, Color bottom) =>
      top == null ? bottom : Color.alphaBlend(top, bottom);
  return {
    for (final MapEntry(key: surface, value: base) in {
      'viewport': theme.backgroundColor,
      'block': theme.block.backgroundColor,
    }.entries)
      for (final row in rows.entries)
        for (final selection in selections.entries)
          for (final span in spans.entries)
            '$surface, ${row.key}, ${selection.key}, ${span.key}': over(
              span.value,
              over(selection.value, over(row.value, base)),
            ),
  };
}

void _expectCodeContrast(GlazeThemeData theme, double ratio) {
  final colors = <String, Color>{
    for (final kind in TokenKind.values)
      kind.name: theme.tokens.styleFor(kind)?.color ?? theme.textStyle.color!,
    'unmatched bracket': theme.overlays.unmatchedBracketStyle.color!,
    for (final (i, color) in [...?theme.rainbowBrackets?.colors].indexed)
      'bracket depth $i': color,
  };
  for (final MapEntry(key: where, value: background) in _codeBackgrounds(
    theme,
  ).entries) {
    for (final MapEntry(key: what, value: color) in colors.entries) {
      expect(
        _contrast(color, background),
        greaterThanOrEqualTo(ratio),
        reason: '$what on $where',
      );
    }
  }
}

const Map<String, GlazeThemeData> _highContrast = {
  'highContrastDark': GlazeThemes.highContrastDark,
  'highContrastLight': GlazeThemes.highContrastLight,
};

void main() {
  test('eight presets under their own names are all different', () {
    const presets = GlazeThemes.byName;
    expect(presets, {
      'oneDark': GlazeThemes.oneDark,
      'githubDark': GlazeThemes.githubDark,
      'githubLight': GlazeThemes.githubLight,
      'vsCodeDark': GlazeThemes.vsCodeDark,
      'vsCodeLight': GlazeThemes.vsCodeLight,
      'sepia': GlazeThemes.sepia,
      'highContrastDark': GlazeThemes.highContrastDark,
      'highContrastLight': GlazeThemes.highContrastLight,
    });
    final names = presets.keys.toList();
    for (var i = 0; i < names.length; i++) {
      for (var j = i + 1; j < names.length; j++) {
        expect(
          presets[names[i]],
          isNot(equals(presets[names[j]])),
          reason: '${names[i]} and ${names[j]}',
        );
      }
    }
  });

  test('contrast ratio follows the definition', () {
    const black = Color(0xFF000000);
    const white = Color(0xFFFFFFFF);
    expect(_contrast(black, white), closeTo(21, 0.001));
    expect(_contrast(const Color(0xFF777777), white), closeTo(4.48, 0.01));
  });

  for (final MapEntry(key: name, value: theme) in _highContrast.entries) {
    test('$name keeps 7 to 1 for code under every fill', () {
      _expectCodeContrast(theme, 7);
    });

    test('$name keeps 7 to 1 in the gutter and the header', () {
      final gutter = theme.gutter;
      final block = theme.block;
      final pairs = {
        'line number': (gutter.textStyle.color!, gutter.backgroundColor),
        'active number': (
          gutter.activeTextStyle.color!,
          gutter.backgroundColor,
        ),
        'added mark': (gutter.addedColor, gutter.backgroundColor),
        'deleted mark': (gutter.deletedColor, gutter.backgroundColor),
        'header text': (
          block.headerTextStyle.color!,
          block.headerBackgroundColor,
        ),
        'header icon': (block.iconColor, block.headerBackgroundColor),
      };
      for (final MapEntry(key: what, value: (color, background))
          in pairs.entries) {
        expect(
          _contrast(color, background),
          greaterThanOrEqualTo(7),
          reason: what,
        );
      }
    });

    test('$name marks kinds by more than color', () {
      final tokens = theme.tokens;
      expect(tokens.keyword?.fontWeight, FontWeight.w700);
      expect(tokens.comment?.fontStyle, FontStyle.italic);
      expect(tokens.docComment?.fontStyle, FontStyle.italic);
      expect(tokens.markupLink?.decoration, TextDecoration.underline);
      expect(
        theme.overlays.unmatchedBracketStyle.decoration,
        TextDecoration.underline,
      );
      expect(
        theme.overlays.activeSearchMatchStyle.decoration,
        TextDecoration.underline,
      );
      final search = theme.overlays.searchMatchStyle;
      expect(search.decoration, TextDecoration.underline);
      expect(search.decorationStyle, TextDecorationStyle.dotted);
    });
  }

  test('sepia keeps 4.5 to 1 for code under every fill', () {
    _expectCodeContrast(GlazeThemes.sepia, 4.5);
    final gutter = GlazeThemes.sepia.gutter;
    expect(
      _contrast(gutter.textStyle.color!, gutter.backgroundColor),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('neighbouring kinds of the new presets differ in color', () {
    for (final theme in [GlazeThemes.sepia, ..._highContrast.values]) {
      final tokens = theme.tokens;
      final colors = {
        tokens.keyword?.color,
        tokens.type?.color,
        tokens.function?.color,
        tokens.string?.color,
        tokens.number?.color,
        tokens.comment?.color,
        tokens.constant?.color,
      };
      expect(colors, hasLength(7));
      expect(colors, isNot(contains(null)));
    }
  });

  test('toTable maps all 31 TokenKind values consistently', () {
    final table = GlazeThemes.oneDark.tokens.toTable();
    for (final kind in TokenKind.values) {
      expect(table[kind], equals(GlazeThemes.oneDark.tokens.styleFor(kind)));
      expect(
        table.byIndex(kind.index),
        equals(GlazeThemes.oneDark.tokens.styleFor(kind)),
      );
    }
    expect(table[TokenKind.plain], isNull);
    expect(table[TokenKind.keyword]?.color, const Color(0xFFC678DD));
  });

  test('GlazeTokenStyles.merge preserves base color with partial patch', () {
    final merged = GlazeThemes.githubDark.tokens.merge(
      const GlazeTokenStyles(comment: TextStyle(fontStyle: FontStyle.italic)),
    );
    expect(merged.comment?.color, const Color(0xFF8B949E));
    expect(merged.comment?.fontStyle, FontStyle.italic);
    expect(merged.keyword?.color, const Color(0xFFFF7B72));
  });

  test('GlazeTokenStyles.fromPalette populates all roles and overrides', () {
    const customComment = TextStyle(color: Color(0xFF123456));
    final styles = GlazeTokenStyles.fromPalette(
      keyword: const Color(0xFFAA0000),
      type: const Color(0xFF00AA00),
      function: const Color(0xFF0000AA),
      string: const Color(0xFF00AAAA),
      number: const Color(0xFFAAAA00),
      comment: const Color(0xFF888888),
      operatorColor: const Color(0xFF222222),
      property: const Color(0xFF333333),
      annotation: const Color(0xFF444444),
      accent: const Color(0xFF555555),
      italicComments: true,
      overrides: const {TokenKind.comment: customComment},
    );
    expect(styles.keyword?.color, const Color(0xFFAA0000));
    expect(styles.docComment?.fontStyle, FontStyle.italic);
    expect(styles.comment, customComment);
    expect(styles.operatorStyle?.color, const Color(0xFF222222));
  });

  test('GlazeThemeData.lerp interpolates tokens, colors, and brackets', () {
    final mid = GlazeThemes.dark.lerp(GlazeThemes.light, 0.5) as GlazeThemeData;
    expect(
      mid.backgroundColor,
      Color.lerp(
        GlazeThemes.dark.backgroundColor,
        GlazeThemes.light.backgroundColor,
        0.5,
      ),
    );
    expect(
      mid.tokens.keyword?.color,
      Color.lerp(
        GlazeThemes.dark.tokens.keyword?.color,
        GlazeThemes.light.tokens.keyword?.color,
        0.5,
      ),
    );
    expect(mid.rainbowBrackets, isNull);

    final midBrackets = GlazeBracketPalette.lerp(
      GlazeBracketPalette.dark,
      GlazeBracketPalette.light,
      0.5,
    )!;
    expect(
      midBrackets.colorAt(0),
      Color.lerp(
        GlazeBracketPalette.dark.colorAt(0),
        GlazeBracketPalette.light.colorAt(0),
        0.5,
      ),
    );
    expect(midBrackets, isNot(equals(GlazeBracketPalette.dark)));
  });

  test('GlazeThemeData.fromPalette builds complete light and dark themes', () {
    final dark = GlazeThemeData.fromPalette(
      brightness: Brightness.dark,
      background: const Color(0xFF101010),
      foreground: const Color(0xFFEEEEEE),
      muted: const Color(0xFF777777),
      border: const Color(0xFF333333),
      accent: const Color(0xFF4FC3F7),
      keyword: const Color(0xFFFF7B72),
      type: const Color(0xFFFFA657),
      function: const Color(0xFFD2A8FF),
      string: const Color(0xFF7EE787),
      number: const Color(0xFF79C0FF),
      comment: const Color(0xFF8B949E),
      operatorColor: const Color(0xFFE6EDF3),
      property: const Color(0xFF79C0FF),
      annotation: const Color(0xFFFFA657),
      rainbowBrackets: GlazeBracketPalette.dark,
    );
    expect(dark.textStyle.letterSpacing, 0);
    expect(dark.rainbowBrackets, GlazeBracketPalette.dark);
    expect(dark.tokens.toTable()[TokenKind.string]?.color, isNotNull);
  });

  test('GlazeThemeData supports copyWith and equality', () {
    final updated = GlazeThemes.oneDark.copyWith(
      backgroundColor: const Color(0xFF000000),
    );
    expect(updated.backgroundColor, const Color(0xFF000000));
    expect(updated, isNot(equals(GlazeThemes.oneDark)));
    expect(updated.tokens, equals(GlazeThemes.oneDark.tokens));
  });

  test('copyWith replaces each value and keeps the others', () {
    const from = GlazeThemes.oneDark;
    const to = GlazeThemes.githubLight;
    expect(from.copyWith(), from);
    expect(
      from.copyWith(
        brightness: to.brightness,
        textStyle: to.textStyle,
        backgroundColor: to.backgroundColor,
        tokens: to.tokens,
        gutter: to.gutter,
        overlays: to.overlays,
        block: to.block,
        rainbowBrackets: GlazeBracketPalette.light,
      ),
      to.withRainbowBrackets(GlazeBracketPalette.light),
    );
  });

  test('the font of a preset changes as the doc comment says', () {
    const base = GlazeThemes.oneDark;
    const font = TextStyle(fontFamily: 'JetBrains Mono', fontSize: 14);
    final theme = base.copyWith(
      textStyle: base.textStyle.merge(font),
      gutter: base.gutter.copyWith(
        textStyle: base.gutter.textStyle.merge(font),
        activeTextStyle: base.gutter.activeTextStyle.merge(font),
      ),
    );
    for (final (style, was) in [
      (theme.textStyle, base.textStyle),
      (theme.gutter.textStyle, base.gutter.textStyle),
      (theme.gutter.activeTextStyle, base.gutter.activeTextStyle),
    ]) {
      expect(style.fontFamily, 'JetBrains Mono');
      expect(style.fontSize, 14);
      expect(style.color, was.color);
    }
  });

  testWidgets('a copy of a theme goes where a theme goes', (tester) async {
    const black = Color(0xFF000000);
    late GlazeThemeData resolved;
    final ThemeExtension<GlazeThemeData> extension = GlazeThemes.oneDark
        .copyWith(backgroundColor: black);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: [extension]),
        home: GlazeTheme(
          data: GlazeThemes.oneDark.copyWith(backgroundColor: black),
          child: Column(
            children: [
              GlazeCodeBlock(
                code: 'a',
                theme: GlazeThemes.oneDark.copyWith(backgroundColor: black),
              ),
              Builder(
                builder: (context) {
                  resolved = context.glazeTheme;
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(resolved.backgroundColor, black);
  });

  test('withRainbowBrackets and withoutRainbowBrackets update palette', () {
    expect(GlazeThemes.oneDark.rainbowBrackets, GlazeBracketPalette.dark);

    final disabled = GlazeThemes.oneDark.withoutRainbowBrackets();
    expect(disabled.rainbowBrackets, isNull);
    expect(disabled.tokens, GlazeThemes.oneDark.tokens);

    final swapped = GlazeThemes.oneDark.withRainbowBrackets(
      GlazeBracketPalette.light,
    );
    expect(swapped.rainbowBrackets, GlazeBracketPalette.light);
    expect(swapped.backgroundColor, GlazeThemes.oneDark.backgroundColor);
  });

  testWidgets('context.glazeTheme resolves ancestor, extension, and fallback', (
    tester,
  ) async {
    late GlazeThemeData resolved;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Builder(
          builder: (context) {
            resolved = context.glazeTheme;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(resolved, GlazeThemes.light);

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('light'),
        theme: ThemeData.light(),
        home: Builder(
          builder: (context) {
            resolved = context.glazeTheme;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(resolved, GlazeThemes.light);

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('dark'),
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) {
            resolved = context.glazeTheme;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(resolved, GlazeThemes.dark);

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('ext'),
        theme: ThemeData.dark().copyWith(
          extensions: const [GlazeThemes.vsCodeDark],
        ),
        home: Builder(
          builder: (context) {
            resolved = context.glazeTheme;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(resolved, GlazeThemes.vsCodeDark);

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('inherited'),
        theme: ThemeData.dark().copyWith(
          extensions: const [GlazeThemes.vsCodeDark],
        ),
        home: GlazeTheme(
          data: GlazeThemes.githubLight,
          child: Builder(
            builder: (context) {
              resolved = context.glazeTheme;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(resolved, GlazeThemes.githubLight);
  });
}
