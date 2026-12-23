// The golden strings are cut where no space belongs.
// ignore_for_file: missing_whitespace_between_adjacent_strings

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze/html.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

/// Declarations by selector of a stylesheet.
Map<String, String> _rules(String css) => {
  for (final line in css.trim().split('\n'))
    for (final selector in line.substring(0, line.indexOf(' { ')).split(', '))
      selector: line.substring(line.indexOf(' { ') + 3, line.length - 2),
};

GlazeThemeData _theme({
  TextStyle textStyle = const TextStyle(color: Color(0xFF111111)),
  GlazeTokenStyles tokens = const GlazeTokenStyles(),
}) {
  const base = GlazeThemes.oneDark;
  return GlazeThemeData(
    brightness: Brightness.light,
    backgroundColor: const Color(0xFFFFFFFF),
    textStyle: textStyle,
    tokens: tokens,
    gutter: base.gutter,
    overlays: base.overlays,
    block: base.block,
  );
}

String _hex(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

void main() {
  test('golden stylesheet', () {
    final theme = _theme(
      textStyle: const TextStyle(
        color: Color(0xFF111111),
        fontFamily: 'JetBrains Mono',
      ),
      tokens: GlazeTokenStyles(
        keyword: const TextStyle(color: Color(0xFF8000FF)),
        operatorStyle: const TextStyle(color: Color(0xFF8000FF)),
        comment: const TextStyle(
          color: Color(0x80808080),
          fontStyle: FontStyle.italic,
        ),
        deleted: TextStyle(
          backgroundColor: const Color(0x1EFF0000),
          fontWeight: FontWeight.w700,
          decoration: TextDecoration.combine([
            TextDecoration.underline,
            TextDecoration.lineThrough,
          ]),
          decorationColor: const Color(0xFFFF0000),
          decorationStyle: TextDecorationStyle.wavy,
        ),
      ),
    );
    expect(
      theme.toStylesheet(),
      '.glz { color:#111111;background-color:#ffffff;'
      "font-family:'JetBrains Mono',monospace }\n"
      '.glz code { font-family:inherit }\n'
      '.glz-keyword, .glz-operator { color:#8000ff }\n'
      '.glz-comment { color:#80808080;font-style:italic }\n'
      '.glz-deleted { background-color:#ff00001e;font-weight:700;'
      'text-decoration-line:underline line-through;'
      'text-decoration-color:#ff0000;text-decoration-style:wavy }\n',
    );
  });

  test('golden inline styles', () {
    const theme = GlazeThemes.oneDark;
    final html = renderHtml(
      dartLanguage.highlight('final x; // y'),
      styles: theme.toInlineStyles(),
    );
    expect(
      '<pre style="${theme.toBaseStyle()}">\n$html</pre>',
      '<pre style="color:#abb2bf;background-color:#282c34;'
          'font-family:monospace">\n'
          '<span style="color:#c678dd">final</span> x; '
          '<span style="color:#5c6370;font-style:italic">// y</span></pre>',
    );
  });

  for (final MapEntry(key: name, value: theme) in GlazeThemes.byName.entries) {
    test('$name has a rule for each kind it styles', () {
      final rules = _rules(theme.toStylesheet());
      final inline = theme.toInlineStyles();
      for (final kind in TokenKind.values) {
        final style = theme.tokens.styleFor(kind);
        final rule = rules['.glz-${kind.name}'];
        expect(rule ?? '', inline[kind], reason: kind.name);
        if (style?.color case final color?) {
          expect(rule, startsWith('color:${_hex(color)}'), reason: kind.name);
        }
        if (style == null) {
          expect(rule, isNull, reason: kind.name);
        }
      }
      expect(rules['.glz'], contains('color:${_hex(theme.textStyle.color!)}'));
      expect(
        rules['.glz'],
        contains('background-color:${_hex(theme.backgroundColor)}'),
      );
    });
  }

  test('a style for plain text goes to the element and is taken back', () {
    final theme = _theme(
      tokens: const GlazeTokenStyles(
        plain: TextStyle(
          color: Color(0xFF222222),
          fontStyle: FontStyle.italic,
          backgroundColor: Color(0xFF333333),
        ),
        keyword: TextStyle(color: Color(0xFF444444)),
      ),
    );
    final rules = _rules(theme.toStylesheet());
    expect(
      rules['.glz'],
      'color:#222222;font-style:italic;background-color:#ffffff;'
      'font-family:monospace',
    );
    expect(rules['.glz-keyword'], 'color:#444444;font-style:normal');
    expect(rules['.glz-markupBold'], 'color:#111111;font-style:normal');
    final inline = theme.toInlineStyles();
    expect(inline[TokenKind.markupBold], '');
    expect(
      inline[TokenKind.plain],
      'color:#222222;background-color:#333333;font-style:italic',
    );
  });

  test('a font family cannot leave its string', () {
    final theme = _theme(
      textStyle: const TextStyle(
        fontFamily: 'a\'"</style>&\\\n}',
        fontFamilyFallback: ['ui-monospace', 'B C'],
      ),
    );
    const families =
        r"font-family:'a\27 \22 \3c /style\3e \26 \5c \a }',"
        "ui-monospace,'B C',monospace";
    expect(theme.toBaseStyle(), 'background-color:#ffffff;$families');
    expect(theme.toStylesheet(), contains(families));
    for (final char in ['"', '<', '>', '&']) {
      expect(theme.toStylesheet(), isNot(contains(char)));
      expect(theme.toBaseStyle(), isNot(contains(char)));
    }
  });

  test('a class name cannot leave its selector', () {
    const theme = GlazeThemes.oneDark;
    for (final hostile in ['a{}', '</style>', 'a b', 'a,body', '1']) {
      expect(
        () => theme.toStylesheet(classPrefix: hostile),
        throwsArgumentError,
      );
      expect(
        () => theme.toStylesheet(codeClass: hostile),
        throwsArgumentError,
      );
    }
    expect(() => theme.toStylesheet(codeClass: ''), throwsArgumentError);
    expect(
      theme.toStylesheet(classPrefix: 'dark-', codeClass: 'dark'),
      allOf(startsWith('.dark {'), contains('.dark-keyword, ')),
    );
  });
}
