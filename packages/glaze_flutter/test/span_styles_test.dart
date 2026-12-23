import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

void main() {
  const line = 'final a = [1, "b"]; // c';
  final snap = dartLanguage.highlight(line);

  test('a builder from styles builds what a builder from a theme does', () {
    final theme = GlazeThemes.oneDark.copyWith(
      rainbowBrackets: GlazeBracketPalette.dark,
    ) as GlazeThemeData;
    final styles = GlazeSpanBuilder.styles(
      theme.tokens,
      textStyle: theme.textStyle,
      rainbowBrackets: theme.rainbowBrackets,
    );
    expect(
      styles.buildHighlightedLine(snap, 0),
      GlazeSpanBuilder(theme).buildHighlightedLine(snap, 0),
    );
    expect(
      styles.buildDocument(snap),
      GlazeSpanBuilder(theme).buildDocument(snap),
    );
  });

  test('without a text style or brackets the spans inherit and stay plain', () {
    const tokens = GlazeTokenStyles(
      keyword: TextStyle(color: Color(0xFF010203)),
    );
    final builder = GlazeSpanBuilder.styles(tokens);
    final span = builder.buildHighlightedLine(snap, 0);
    expect(span.style, isNull);
    expect(span.toPlainText(), line);
    expect((span.children!.first as TextSpan).style, tokens.keyword);
    expect(builder.buildLine('(a)', LineTokens.empty).text, '(a)');
    expect(builder.buildLine('', LineTokens.empty).style, isNull);
  });

  test('a builder from styles has a theme only once it is given one', () {
    final builder = GlazeSpanBuilder.styles(const GlazeTokenStyles());
    expect(builder.theme, isNull);
    builder.updateTheme(GlazeThemes.githubDark);
    expect(builder.theme, GlazeThemes.githubDark);
    final span = builder.buildHighlightedLine(snap, 0);
    expect(
      span,
      GlazeSpanBuilder(GlazeThemes.githubDark).buildHighlightedLine(snap, 0),
    );
  });

  test('setting the theme changes the token styles of the next line', () {
    final builder = GlazeSpanBuilder(GlazeThemes.oneDark)
      ..buildHighlightedLine(snap, 0)
      ..theme = GlazeThemes.githubDark;
    expect(builder.theme, GlazeThemes.githubDark);
    expect(
      builder.buildHighlightedLine(snap, 0),
      GlazeSpanBuilder(GlazeThemes.githubDark).buildHighlightedLine(snap, 0),
    );
  });
}
