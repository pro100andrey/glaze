import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze/ansi.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

void main() {
  test('converts all presets to valid TrueColor ANSI SGR tables', () {
    final sample = dartLanguage.highlight('final count = 42; // hi');
    for (final entry in GlazeThemes.byName.entries) {
      final styles = entry.value.toAnsiStyles();
      for (final kind in TokenKind.values) {
        expect(() => checkAnsiSgr(styles[kind]), returnsNormally);
      }
      final rendered = renderAnsi(sample, styles: styles);
      expect(rendered, contains('\x1B[38;2;'), reason: entry.key);
      expect(rendered, contains('\x1B[0m'), reason: entry.key);
    }
  });

  test('maps bold, italic, underline, strikethrough, and background', () {
    final theme = GlazeThemes.oneDark.copyWith(
      tokens: GlazeThemes.oneDark.tokens.copyWith(
        keyword: const TextStyle(
          color: Color(0xFFFF00AA),
          backgroundColor: Color(0xFF112233),
          fontWeight: FontWeight.w700,
          fontStyle: FontStyle.italic,
          decoration: TextDecoration.underline,
        ),
        deleted: const TextStyle(
          color: Color(0xFFCC3344),
          decoration: TextDecoration.lineThrough,
        ),
      ),
    );
    final withoutBg = theme.toAnsiStyles();
    expect(withoutBg[TokenKind.keyword], '1;3;4;38;2;255;0;170');
    expect(withoutBg[TokenKind.deleted], '9;38;2;204;51;68');

    final withBg = theme.toAnsiStyles(includeBackground: true);
    expect(
      withBg[TokenKind.keyword],
      '1;3;4;38;2;255;0;170;48;2;17;34;51',
    );
  });
}
