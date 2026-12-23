import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:glaze_flutter/src/theme/vscode_theme.dart';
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

/// A rule of `tokenColors`.
Map<String, Object?> _rule(Object? scope, [String? color, String? font]) => {
  'scope': ?scope,
  'settings': {'foreground': ?color, 'fontStyle': ?font},
};

GlazeThemeData _theme({
  List<Object?> rules = const [],
  Map<String, Object?> colors = const {},
  String? type,
}) => parseVsCodeTheme(
  jsonEncode({'type': ?type, 'colors': colors, 'tokenColors': rules}),
);

Color? _colorOf(GlazeThemeData theme, TokenKind kind) =>
    theme.tokens.styleFor(kind)?.color;

const _red = Color(0xFFFF0000);
const _green = Color(0xFF00FF00);
const _blue = Color(0xFF0000FF);

Matcher _formatError(Object message) => throwsA(
  isA<FormatException>().having((e) => e.message, 'message', message),
);

void main() {
  group('scope rules', () {
    test('the longer selector wins', () {
      final theme = _theme(
        rules: [
          _rule('comment.block.documentation', '#00FF00'),
          _rule('comment', '#FF0000'),
        ],
      );
      expect(_colorOf(theme, TokenKind.comment), _red);
      expect(_colorOf(theme, TokenKind.docComment), _green);
    });

    test('the later of two equal rules wins', () {
      final theme = _theme(
        rules: [_rule('string', '#FF0000'), _rule('string', '#00FF00')],
      );
      expect(_colorOf(theme, TokenKind.string), _green);
    });

    test('a selector matches whole scope parts only', () {
      final theme = _theme(rules: [_rule('comm', '#FF0000')]);
      expect(theme.tokens.comment, isNull);
    });

    test('color and font style come from their own best rule', () {
      final theme = _theme(
        rules: [
          _rule('comment', '#FF0000', 'italic'),
          _rule('comment.block', null, 'bold'),
          _rule('comment.block.documentation', '#00FF00'),
        ],
      );
      expect(
        theme.tokens.docComment,
        const TextStyle(color: _green, fontWeight: FontWeight.w700),
      );
    });

    test('font styles combine and an empty one resets', () {
      final theme = _theme(
        rules: [
          _rule('markup', '#FF0000', 'italic'),
          _rule('markup.bold', null, ''),
          _rule('markup.italic', null, 'bold italic underline strikethrough'),
          _rule('markup.inserted', null, 'strikethrough'),
        ],
      );
      expect(theme.tokens.markupBold, const TextStyle(color: _red));
      expect(
        theme.tokens.markupItalic,
        TextStyle(
          color: _red,
          fontWeight: FontWeight.w700,
          fontStyle: FontStyle.italic,
          decoration: TextDecoration.combine(const [
            TextDecoration.underline,
            TextDecoration.lineThrough,
          ]),
        ),
      );
      expect(theme.tokens.inserted?.decoration, TextDecoration.lineThrough);
    });

    test('markdown emphasis needs no rule', () {
      final tokens = _theme().tokens;
      expect(tokens.markupBold?.fontWeight, FontWeight.w700);
      expect(tokens.markupItalic?.fontStyle, FontStyle.italic);
    });

    test('a list and commas name several selectors', () {
      final theme = _theme(
        rules: [
          _rule(['string', 'constant.numeric'], '#FF0000'),
          _rule(' comment , keyword ,', '#00FF00'),
        ],
      );
      expect(_colorOf(theme, TokenKind.string), _red);
      expect(_colorOf(theme, TokenKind.number), _red);
      expect(_colorOf(theme, TokenKind.comment), _green);
      expect(_colorOf(theme, TokenKind.keyword), _green);
    });

    test('descendants, exclusions, and groups are skipped', () {
      final theme = _theme(
        rules: [
          _rule('source.css variable', '#FF0000'),
          _rule('string - string.regexp', '#FF0000'),
          _rule('-comment', '#FF0000'),
          _rule('source - (comment, keyword, constant)', '#FF0000'),
          _rule('(entity.name.type)', '#FF0000'),
          _rule('meta > keyword', '#FF0000'),
        ],
      );
      for (final kind in [
        TokenKind.variable,
        TokenKind.string,
        TokenKind.comment,
        TokenKind.keyword,
        TokenKind.constant,
        TokenKind.type,
      ]) {
        expect(_colorOf(theme, kind), isNull, reason: kind.name);
      }
    });

    test('a name with a hyphen is not an exclusion', () {
      final theme = _theme(
        rules: [_rule('support.type.property-name', '#FF0000')],
      );
      expect(_colorOf(theme, TokenKind.key), _red);
    });

    test('a function takes either of its usual scopes', () {
      for (final scope in ['entity.name.function', 'support.function']) {
        final theme = _theme(rules: [_rule(scope, '#FF0000')]);
        expect(_colorOf(theme, TokenKind.function), _red, reason: scope);
      }
    });

    test('the first scope of a kind that a rule matches decides', () {
      final theme = _theme(
        rules: [
          _rule('support.function', '#00FF00'),
          _rule('entity.name.function', '#FF0000'),
        ],
      );
      expect(_colorOf(theme, TokenKind.function), _red);
    });

    test('a kind with no rule takes the style of a related kind', () {
      final theme = _theme(
        rules: [_rule('comment', '#FF0000'), _rule('string', '#00FF00')],
      );
      expect(_colorOf(theme, TokenKind.docComment), _red);
      expect(_colorOf(theme, TokenKind.regex), _green);
      expect(_colorOf(theme, TokenKind.markupCode), _green);
      expect(theme.tokens.keyword, isNull);
      expect(theme.tokens.plain, isNull);
    });

    test('a reset alone keeps a kind from the style of a related one', () {
      final theme = _theme(
        rules: [
          _rule('keyword', '#FF0000', 'italic'),
          _rule('constant.language', null, ''),
        ],
      );
      expect(theme.tokens.constant, const TextStyle());
    });

    test('each kind with its own scope has one', () {
      const scopes = {
        'keyword.control': TokenKind.keyword,
        'entity.name.type': TokenKind.type,
        'variable.other.readwrite': TokenKind.variable,
        'constant.language': TokenKind.constant,
        'constant.character.escape': TokenKind.escape,
        'punctuation.definition.template-expression': TokenKind.interpolation,
        'storage.type.annotation': TokenKind.annotation,
        'meta.object-literal.key': TokenKind.key,
        'punctuation.separator': TokenKind.punctuation,
        'keyword.operator': TokenKind.operator,
        'markup.inserted': TokenKind.inserted,
        'markup.deleted': TokenKind.deleted,
        'meta.diff.header': TokenKind.heading,
        'entity.name.tag': TokenKind.tag,
        'entity.other.attribute-name': TokenKind.attribute,
        'variable.other.property': TokenKind.property,
        'entity.name.namespace': TokenKind.namespace,
        'entity.name.selector': TokenKind.selector,
        'string.regexp': TokenKind.regex,
        'meta.preprocessor': TokenKind.macro,
        'markup.heading': TokenKind.markupHeading,
        'markup.underline.link': TokenKind.markupLink,
        'markup.inline.raw': TokenKind.markupCode,
      };
      for (final MapEntry(key: scope, value: kind) in scopes.entries) {
        final theme = _theme(rules: [_rule(scope, '#FF0000')]);
        expect(_colorOf(theme, kind), _red, reason: scope);
      }
    });
  });

  group('text', () {
    test('comments and trailing commas are accepted', () {
      const text = '''
\uFEFF// A theme.
{
  "\$schema": "vscode://schemas/color-theme", /* a
  block */
  "name": "quote \\" // not a comment /* nor this */ , ]",
  "colors": { "editor.background": "#101010", /**/ },
  "tokenColors": [
    { "scope": "string", "settings": { "foreground": "#FF0000" } }, // last
  ],
}
// the end''';
      final theme = parseVsCodeTheme(text);
      expect(theme.backgroundColor, const Color(0xFF101010));
      expect(_colorOf(theme, TokenKind.string), _red);
    });

    test('a string keeps its slashes', () {
      const text = '{"a": "x://y", "b": "/*", "c": ",}"}';
      expect(identical(cleanThemeJson(text), text), isTrue);
    });

    test('cleaning keeps offsets, lines, and surrogate pairs', () {
      const text = '{"a": "😀", // 😀\r\n/* 😀\n */ "b": [1,],}';
      final cleaned = cleanThemeJson(text);
      expect(cleaned.length, text.length);
      expect(cleaned.indexOf('\r\n'), text.indexOf('\r\n'));
      expect(jsonDecode(cleaned), {
        'a': '😀',
        'b': [1],
      });
    });

    test('a comment may end at a carriage return or the end', () {
      expect(jsonDecode(cleanThemeJson('//x\r{}//y')), <String, Object?>{});
    });

    test('a comma with no value before it stays an error', () {
      for (final text in ['{,}', '{"a":[,]}', '{"a":,}', '{"a":[1,,]}']) {
        expect(
          () => parseVsCodeTheme(text),
          throwsFormatException,
          reason: text,
        );
      }
    });

    test('an error points into the original text', () {
      const text = '/* c */\n{"a": }';
      expect(
        () => parseVsCodeTheme(text),
        throwsA(
          isA<FormatException>()
              .having((e) => e.source, 'source', text)
              .having((e) => e.offset, 'offset', text.indexOf('}')),
        ),
      );
    });

    test('an unterminated comment or string is an error', () {
      expect(
        () => parseVsCodeTheme('{} /*'),
        _formatError('Unterminated comment'),
      );
      expect(() => parseVsCodeTheme(r'{"a": "b\'), throwsFormatException);
      expect(() => parseVsCodeTheme(''), throwsFormatException);
      expect(() => parseVsCodeTheme('/'), throwsFormatException);
    });

    test('the top level must be an object', () {
      expect(
        () => parseVsCodeTheme('[]'),
        _formatError(contains('JSON object')),
      );
    });

    test('values of a wrong type are skipped', () {
      final theme = parseVsCodeTheme(
        jsonEncode({
          'type': 1,
          'include': 2,
          'colors': {
            'editor.background': 3,
            'editor.foreground': '#12345',
            'editorLineNumber.foreground': '#GGGGGG',
          },
          'settings': 'x',
          'tokenColors': [
            4,
            {'scope': 'string'},
            {'scope': 'string', 'settings': 5},
            {
              'scope': 6,
              'settings': {'foreground': '#FF0000'},
            },
            {
              'scope': [7, 'comment'],
              'settings': {'foreground': '#00FF00', 'fontStyle': 8},
            },
          ],
          'semanticTokenColors': {'variable': '#FF0000'},
        }),
      );
      expect(theme.tokens.string, isNull);
      expect(theme.tokens.variable, isNull);
      expect(theme.tokens.comment, const TextStyle(color: _green));
      expect(theme.backgroundColor, const Color(0xFF1E1E1E));
    });

    test('colors have 3, 4, 6, or 8 digits', () {
      const colors = {
        '#f00': _red,
        '#0F08': Color(0x8800FF00),
        '#0000ff': _blue,
        '#FfEeDd80': Color(0x80FFEEDD),
      };
      for (final MapEntry(key: text, value: color) in colors.entries) {
        final theme = _theme(rules: [_rule('string', text)]);
        expect(_colorOf(theme, TokenKind.string), color, reason: text);
      }
    });
  });

  group('include', () {
    String? Function(String) files(Map<String, Object?> files) =>
        (path) => files[path] == null ? null : jsonEncode(files[path]);

    test('the included theme applies first, through any number of files', () {
      final theme = parseVsCodeTheme(
        jsonEncode({
          'include': './middle.json',
          'colors': {'editor.foreground': '#00FF00'},
          'tokenColors': [_rule('string', '#00FF00')],
        }),
        resolveInclude: files({
          './middle.json': {'include': './base.json'},
          './base.json': {
            'type': 'light',
            'colors': {
              'editor.background': '#101010',
              'editor.foreground': '#FF0000',
            },
            'tokenColors': [
              _rule('string', '#FF0000'),
              _rule('comment', '#0000FF'),
            ],
          },
        }),
      );
      expect(theme.brightness, Brightness.light);
      expect(theme.backgroundColor, const Color(0xFF101010));
      expect(theme.textStyle.color, _green);
      expect(_colorOf(theme, TokenKind.string), _green);
      expect(_colorOf(theme, TokenKind.comment), _blue);
    });

    test('a name in an included file is relative to its folder', () {
      final asked = <String>[];
      final resolve = files({
        './a/one.json': {'include': './two.json'},
        'a/two.json': {'include': '../three.json'},
        'three.json': <String, Object?>{},
      });
      parseVsCodeTheme(
        '{"include": "./a/one.json"}',
        resolveInclude: (path) {
          asked.add(path);
          return resolve(path);
        },
      );
      expect(asked, ['./a/one.json', 'a/two.json', 'three.json']);
    });

    test('a missing file is named', () {
      const text = '{"include": "./dark_vs.json"}';
      expect(
        () => parseVsCodeTheme(text),
        _formatError(contains('./dark_vs.json')),
      );
      expect(
        () => parseVsCodeTheme(text, resolveInclude: (_) => null),
        _formatError(contains('./dark_vs.json')),
      );
    });

    test('a cycle is an error', () {
      expect(
        () => parseVsCodeTheme(
          '{"include": "./a.json"}',
          resolveInclude: files({
            './a.json': {'include': './b.json'},
            './b.json': {'include': 'a.json'},
          }),
        ),
        _formatError(allOf(contains('include each other'), contains('a.json'))),
      );
    });

    test('too many files inside each other are an error', () {
      var asked = 0;
      expect(
        () => parseVsCodeTheme(
          '{"include": "a/b.json"}',
          resolveInclude: (_) {
            asked++;
            return '{"include": "a/b.json"}';
          },
        ),
        _formatError(
          allOf(contains('nest too deeply'), contains('a/a/b.json')),
        ),
      );
      expect(asked, 32);
    });

    test('two files may include the same one', () {
      final theme = parseVsCodeTheme(
        '{"include": "a.json", "tokenColors": "b.json"}',
        resolveInclude: files({
          'a.json': {'include': 'c.json'},
          'b.json': {'include': 'c.json'},
          'c.json': <String, Object?>{},
        }),
      );
      expect(theme.brightness, Brightness.dark);
    });

    test('an error in an included file names it', () {
      expect(
        () => parseVsCodeTheme(
          '{"include": "a.json"}',
          resolveInclude: (_) => '{',
        ),
        _formatError(startsWith('a.json: ')),
      );
    });

    test('tokenColors may name a JSON file', () {
      final theme = parseVsCodeTheme(
        '{"tokenColors": "./rules.json"}',
        resolveInclude: files({
          './rules.json': {
            'settings': [_rule('string', '#FF0000')],
          },
        }),
      );
      expect(_colorOf(theme, TokenKind.string), _red);
    });

    test('a .tmTheme file is not supported', () {
      expect(
        () => parseVsCodeTheme(
          '{"tokenColors": "./Old.tmTheme"}',
          resolveInclude: (_) => '<plist/>',
        ),
        _formatError(allOf(contains('Old.tmTheme'), contains('not supported'))),
      );
    });
  });

  group('brightness', () {
    test('type decides', () {
      const types = {
        'dark': Brightness.dark,
        'hc': Brightness.dark,
        'light': Brightness.light,
        'hcLight': Brightness.light,
      };
      for (final MapEntry(key: type, value: brightness) in types.entries) {
        expect(_theme(type: type).brightness, brightness, reason: type);
      }
    });

    test('without a type the background decides', () {
      expect(
        _theme(colors: {'editor.background': '#1E1E1E'}).brightness,
        Brightness.dark,
      );
      expect(
        _theme(colors: {'editor.background': '#F5F5F5'}).brightness,
        Brightness.light,
      );
    });

    test('the rule without a scope holds the general colors', () {
      final theme = _theme(
        rules: [
          {
            'settings': {'background': '#FDF6E3', 'foreground': '#586E75'},
          },
        ],
      );
      expect(theme.brightness, Brightness.light);
      expect(theme.backgroundColor, const Color(0xFFFDF6E3));
      expect(theme.textStyle.color, const Color(0xFF586E75));
    });

    test('the workbench colors win over that rule', () {
      final theme = _theme(
        colors: {
          'editor.background': '#000000',
          'editor.foreground': '#FFFFFF',
        },
        rules: [
          {
            'settings': {'background': '#FF0000', 'foreground': '#00FF00'},
          },
        ],
      );
      expect(theme.backgroundColor, const Color(0xFF000000));
      expect(theme.textStyle.color, const Color(0xFFFFFFFF));
    });

    test('with no background, the text colors decide', () {
      final light = _theme(rules: [_rule('string', '#0F4A85')]);
      expect(light.brightness, Brightness.light);
      expect(light.backgroundColor, const Color(0xFFFFFFFF));
      final dark = _theme(rules: [_rule('string', '#CE9178')]);
      expect(dark.brightness, Brightness.dark);
      expect(dark.backgroundColor, const Color(0xFF1E1E1E));
      final general = _theme(colors: {'editor.foreground': '#222222'});
      expect(general.brightness, Brightness.light);
    });

    test('a missing background is the default of the type', () {
      const types = {
        'dark': 0xFF1E1E1E,
        'light': 0xFFFFFFFF,
        'hc': 0xFF000000,
        'hcLight': 0xFFFFFFFF,
      };
      for (final MapEntry(key: type, value: color) in types.entries) {
        expect(_theme(type: type).backgroundColor, Color(color), reason: type);
      }
    });
  });

  group('workbench colors', () {
    test('are taken from the theme', () {
      final theme = _theme(
        colors: {
          'editor.background': '#000000',
          'editor.foreground': '#FFFFFF',
          'editorGutter.background': '#010101',
          'editorLineNumber.foreground': '#020202',
          'editorLineNumber.activeForeground': '#030303',
          'editor.selectionBackground': '#040404',
          'editor.lineHighlightBackground': '#050505',
          'editor.findMatchHighlightBackground': '#060606',
          'editor.findMatchBackground': '#070707',
          'editorBracketMatch.background': '#080808',
          'diffEditor.insertedTextBackground': '#090909',
          'diffEditor.removedTextBackground': '#0A0A0A',
          'editorGutter.addedBackground': '#0B0B0B',
          'editorGutter.deletedBackground': '#0C0C0C',
          'editorGroupHeader.tabsBackground': '#0D0D0D',
          'editorGroup.border': '#0E0E0E',
          'editorBracketHighlight.unexpectedBracket.foreground': '#0F0F0F',
        },
      );
      Color grey(int v) => Color.fromARGB(255, v, v, v);
      final gutter = theme.gutter;
      final overlays = theme.overlays;
      expect(
        [
          gutter.backgroundColor,
          gutter.textStyle.color,
          gutter.activeTextStyle.color,
          overlays.selectionColor,
          overlays.activeLineColor,
          overlays.searchMatchStyle.backgroundColor,
          overlays.activeSearchMatchStyle.backgroundColor,
          overlays.matchingBracketStyle.backgroundColor,
          overlays.diffInsertedFill,
          overlays.diffDeletedFill,
          gutter.addedColor,
          gutter.deletedColor,
          theme.block.headerBackgroundColor,
          theme.block.borderColor,
          overlays.unmatchedBracketStyle.color,
        ],
        [for (var i = 1; i <= 15; i++) grey(i)],
      );
    });

    test('a diff line color wins over a diff text color', () {
      final theme = _theme(
        colors: {
          'diffEditor.insertedLineBackground': '#FF000020',
          'diffEditor.insertedTextBackground': '#00FF0020',
        },
      );
      expect(theme.overlays.diffInsertedFill, const Color(0x20FF0000));
    });

    test('rainbow brackets are on only when the theme sets them', () {
      expect(_theme().rainbowBrackets, isNull);
      final theme = _theme(
        colors: {
          'editorBracketHighlight.foreground1': '#FF0000',
          'editorBracketHighlight.foreground2': '#00FF00',
          'editorBracketHighlight.foreground3': '#00000000',
        },
      );
      expect(theme.rainbowBrackets?.colors, [_red, _green]);
    });

    const pairs = {
      'dark': ('#1E1E1E', '#D4D4D4'),
      'light': ('#FFFFFF', '#000000'),
      'faint': ('#002B36', '#839496'),
      'too faint': ('#808080', '#909090'),
    };
    for (final MapEntry(key: name, value: (back, fore)) in pairs.entries) {
      test('made for a $name theme, line numbers stay readable', () {
        final theme = _theme(
          colors: {'editor.background': back, 'editor.foreground': fore},
        );
        final gutter = theme.gutter;
        for (final style in [gutter.textStyle, gutter.activeTextStyle]) {
          expect(
            _contrast(style.color!, gutter.backgroundColor),
            greaterThanOrEqualTo(3),
          );
        }
        expect(
          _contrast(
            theme.block.headerTextStyle.color!,
            theme.block.headerBackgroundColor,
          ),
          greaterThanOrEqualTo(4.5),
        );
      });
    }

    test('every fill is set without a color for it', () {
      final theme = _theme();
      final overlays = theme.overlays;
      for (final color in [
        overlays.selectionColor,
        overlays.activeLineColor,
        overlays.searchMatchStyle.backgroundColor!,
        overlays.activeSearchMatchStyle.backgroundColor!,
        overlays.matchingBracketStyle.backgroundColor!,
        overlays.diffInsertedFill,
        overlays.diffDeletedFill,
      ]) {
        expect(color.a, inExclusiveRange(0, 1));
      }
      expect(theme.gutter.addedColor, isNot(theme.gutter.deletedColor));
    });

    test('a fill that hides the text is made weaker', () {
      final theme = _theme(
        colors: {
          'editor.background': '#000000',
          'editor.foreground': '#FFFFFF',
          'editor.selectionBackground': '#FFFFFF',
        },
      );
      final selected = Color.alphaBlend(
        theme.overlays.selectionColor,
        theme.backgroundColor,
      );
      expect(
        _contrast(theme.textStyle.color!, selected),
        greaterThanOrEqualTo(4.5),
      );
      expect(theme.overlays.selectionColor.a, greaterThan(0.2));
    });

    test('the font is the one of the presets', () {
      final style = _theme().textStyle;
      final preset = GlazeThemes.dark.textStyle;
      expect(style.fontFamily, preset.fontFamily);
      expect(style.fontSize, preset.fontSize);
      expect(style.height, preset.height);
    });
  });

  testWidgets('a code block draws with an imported theme', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: GlazeCodeBlock(
          code: 'final a = 1; // b',
          path: 'a.dart',
          theme: _theme(rules: [_rule('keyword', '#FF0000')]),
          showLineNumbers: true,
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
