import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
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
    ) as GlazeThemeData;
    expect(updated.backgroundColor, const Color(0xFF000000));
    expect(updated, isNot(equals(GlazeThemes.oneDark)));
    expect(updated.tokens, equals(GlazeThemes.oneDark.tokens));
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
