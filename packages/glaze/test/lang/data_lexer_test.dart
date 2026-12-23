import 'dart:convert';
import 'dart:math';

import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:test/test.dart';

/// The runs of [source] that are not plain, as `kind:text`, per line.
List<List<String>> _runs(Language language, String source) {
  final code = language.highlight(source);
  return [
    for (var i = 0; i < code.lineCount; i++)
      [
        for (final run in code.runsOf(i))
          if (run.kind != TokenKind.plain)
            [
              run.kind.name,
              code.lineText(i).substring(run.start, run.end),
            ].join(':'),
      ],
  ];
}

/// The runs of a one-line [source].
List<String> _line(Language language, String source) =>
    _runs(language, source).first;

Language _language(DataLexer lexer) => lexer.toLanguage(name: 'x');

/// Throws an [ArgumentError] whose value is [value].
Matcher _refuses(Object value) => throwsA(
  isA<ArgumentError>()
      .having((e) => e.invalidValue, 'invalidValue', value)
      .having((e) => '$e', 'toString', contains(Error.safeToString(value))),
);

void main() {
  final demo = DataLexer(
    words: {
      TokenKind.keyword: ['let', 'show'],
      TokenKind.type: ['int'],
      TokenKind.constant: ['yes'],
    },
    lineComments: ['--'],
    blockComments: [(open: '{-', close: '-}')],
    strings: const [StringDelimiter("'")],
  ).toLanguage(name: 'demo', aliases: ['dm'], extensions: ['demo']);

  group('a language of data', () {
    test('colors words, comments, strings, numbers, and calls', () {
      expect(_line(demo, r"let int x = f(yes, 'a\n', 1.5e-3); -- end"), [
        'keyword:let',
        'type:int',
        'operator:=',
        'function:f',
        'punctuation:(',
        'constant:yes',
        'punctuation:,',
        "string:'a",
        r'escape:\n',
        "string:'",
        'punctuation:,',
        'number:1.5e-3',
        'punctuation:);',
        'comment:-- end',
      ]);
    });

    test('goes on with an open comment on the next line', () {
      expect(_runs(demo, 'x {- one\nlet\ntwo -} let'), [
        ['comment:{- one'],
        ['comment:let'],
        ['comment:two -}', 'keyword:let'],
      ]);
    });

    test('ends a string at the end of its line unless it may go on', () {
      expect(_runs(demo, "'open\nlet"), [
        ["string:'open"],
        ['keyword:let'],
      ]);
      final long = _language(
        DataLexer(
          words: {
            TokenKind.keyword: ['let'],
          },
          strings: const [StringDelimiter("'''", multiline: true)],
        ),
      );
      expect(_runs(long, "'''a\nlet ''\n''' let"), [
        ["string:'''a"],
        ["string:let ''"],
        ["string:'''", 'keyword:let'],
      ]);
    });

    test('has raw strings, closers of their own, and no escape', () {
      final language = _language(
        DataLexer(
          strings: const [
            StringDelimiter('"'),
            StringDelimiter('r"', close: '"', raw: true),
            StringDelimiter('«', close: '»'),
          ],
        ),
      );
      expect(_line(language, r'r"a\" + 1'), [
        r'string:r"a\"',
        'operator:+',
        'number:1',
      ]);
      expect(_line(language, '«a» bar"b"'), ['string:«a»', 'string:"b"']);
      final none = _language(
        DataLexer(strings: const [StringDelimiter('"')], escape: null),
      );
      expect(_line(none, r'"a\" 1'), [r'string:"a\"', 'number:1']);
      final caret = _language(
        DataLexer(strings: const [StringDelimiter('"')], escape: '^'),
      );
      expect(_line(caret, '"^🚀^'), [
        'string:"',
        'escape:^🚀^',
      ]);
    });

    test('takes the longest of two markers', () {
      final language = _language(
        DataLexer(
          lineComments: ['--'],
          blockComments: [(open: '--[[', close: ']]')],
        ),
      );
      expect(_line(language, '--[[a]] 1'), ['comment:--[[a]]', 'number:1']);
      expect(_line(language, '--[a]] 1'), ['comment:--[a]] 1']);
      final slashes = _language(
        DataLexer(
          lineComments: ['//'],
          strings: const [StringDelimiter('///', close: ';')],
        ),
      );
      expect(_line(slashes, '///a; 1'), ['string:///a;', 'number:1']);
    });

    test('nests block comments only when told to', () {
      for (final nested in [false, true]) {
        final language = _language(
          DataLexer(
            blockComments: [(open: '(*', close: '*)')],
            nestedComments: nested,
          ),
        );
        expect(_runs(language, '(* a (* b\n*) 1\n*) 2').sublist(1), [
          if (nested) ...[
            ['comment:*) 1'],
            ['comment:*)', 'number:2'],
          ] else ...[
            ['comment:*)', 'number:1'],
            ['operator:*', 'punctuation:)', 'number:2'],
          ],
        ]);
      }
    });

    test('keeps no more than maxDepth comments open', () {
      final language = _language(
        DataLexer(
          blockComments: [(open: '(*', close: '*)')],
          nestedComments: true,
        ),
      );
      final source = '${'(*' * 200}\n${'*)' * StateTable.maxDepth} 1';
      expect(_runs(language, source).last.last, 'number:1');
    });

    test('adds units to names', () {
      final language = _language(
        DataLexer(
          words: {
            TokenKind.keyword: ['set-car!', r'$if', '@'],
          },
          wordCharacters: r'-!$@',
          lineComments: ['--'],
        ),
      );
      expect(_line(language, r'(set-car! a--b $if @ -1 - (2)) --c'), [
        'punctuation:(',
        'keyword:set-car!',
        r'keyword:$if',
        'keyword:@',
        'operator:-',
        'number:1',
        'operator:-',
        'punctuation:(',
        'number:2',
        'punctuation:))',
        'comment:--c',
      ]);
    });

    test('finds a marker of letters as a whole name only', () {
      final language = _language(DataLexer(lineComments: ['rem']));
      expect(_line(language, 'remove prem 1'), ['number:1']);
      expect(_line(language, 'x rem 1'), ['comment:rem 1']);
      expect(_line(language, 'rem'), ['comment:rem']);
    });

    test('ends a name at a marker outside ASCII', () {
      final language = _language(
        DataLexer(
          words: {
            TokenKind.keyword: ['если', 'if'],
          },
          lineComments: ['※'],
          strings: const [StringDelimiter('«', close: '»')],
        ),
      );
      expect(_line(language, 'если«a»if※b'), [
        'keyword:если',
        'string:«a»',
        'keyword:if',
        'comment:※b',
      ]);
    });

    test('matches words outside ASCII and in any case', () {
      for (final caseless in [false, true]) {
        final language = _language(
          DataLexer(
            words: {
              TokenKind.keyword: ['Если', 'End', 'x' * 300],
            },
            caseless: caseless,
          ),
        );
        expect(_line(language, 'Если End ${'x' * 300} Еслu'), [
          'keyword:Если',
          'keyword:End',
          'keyword:${'x' * 300}',
        ]);
        expect(_line(language, 'ЕслИ END'), [if (caseless) 'keyword:END']);
      }
    });

    test('slices no string of an ASCII source', () {
      final language = _language(
        DataLexer(
          words: {
            TokenKind.keyword: ['если', 'if'],
          },
          lineComments: ['#'],
        ),
      );
      final source = SourceDocument.fromUtf8(utf8.encode('if abcd(e) # f\n'));
      final highlighter = Highlighter(language, source)..catchUp(10);
      expect(highlighter.lineTokenCount(0), greaterThan(0));
      expect(source.linesMade, 0);
      expect(highlighter.linesSliced, 0);
    });

    test('leaves names before ( alone when told to', () {
      final language = _language(DataLexer(functionCalls: false));
      expect(_line(language, 'f (x)'), ['punctuation:(', 'punctuation:)']);
    });

    test('takes // after : for no comment', () {
      final language = _language(DataLexer(lineComments: ['//', '#']));
      expect(_line(language, 'https://a.b/c // d'), [
        'punctuation::',
        'operator://',
        'punctuation:.',
        'operator:/',
        'comment:// d',
      ]);
      expect(_line(language, 'file:///a'), [
        'punctuation::',
        'operator:///',
      ]);
      expect(_line(language, 'a:#b'), ['punctuation::', 'comment:#b']);
    });

    test('gives its markers and quotes to an editor', () {
      final lexer = DataLexer(
        lineComments: ['--', '#'],
        blockComments: [(open: '{-', close: '-}')],
        strings: const [
          StringDelimiter('"'),
          StringDelimiter('"""'),
          StringDelimiter('«', close: '»'),
          StringDelimiter('`', raw: true),
        ],
      );
      const editing = EditingData(
        lineComment: '--',
        blockComment: (open: '{-', close: '-}'),
        quotes: '"`',
      );
      expect(lexer.editing, editing);
      expect(lexer.toLanguage(name: 'x').editing, editing);
      expect(DataLexer().editing, const EditingData());
    });

    test('is found by its name, alias, and file', () {
      final registry = LanguageRegistry.standard.fork()..register(demo);
      expect(registry.named('dm'), same(demo));
      expect(registry.forFile('a.demo'), same(demo));
    });
  });

  group('refuses data that cannot work', () {
    test('markers', () {
      for (final marker in ['', 'a\nb', 'a\r', ' #', '\t#', '\uD800']) {
        expect(
          () => DataLexer(lineComments: [marker]),
          _refuses(marker),
          reason: marker,
        );
        expect(
          () => DataLexer(blockComments: [(open: marker, close: 'x')]),
          _refuses(marker),
          reason: marker,
        );
        expect(
          () => DataLexer(strings: [StringDelimiter(marker)]),
          _refuses(marker),
          reason: marker,
        );
      }
      for (final close in ['', '\n']) {
        expect(
          () => DataLexer(blockComments: [(open: '{', close: close)]),
          _refuses(close),
        );
        expect(
          () => DataLexer(strings: [StringDelimiter('"', close: close)]),
          _refuses(close),
        );
      }
    });

    test('one opening marker for two things', () {
      expect(() => DataLexer(lineComments: ['#', '#']), _refuses('#'));
      expect(
        () => DataLexer(
          lineComments: ['%'],
          blockComments: [(open: '%', close: '%}')],
        ),
        _refuses('%'),
      );
      expect(
        () => DataLexer(
          lineComments: ['"'],
          strings: const [StringDelimiter('"')],
        ),
        _refuses('"'),
      );
    });

    test('words', () {
      for (final word in [
        '',
        'a b',
        'a\nb',
        'a\tb',
        'end-of',
        '#if',
        '9x',
        '\uDC00',
      ]) {
        expect(
          () => DataLexer(
            words: {
              TokenKind.keyword: [word],
            },
          ),
          _refuses(word),
          reason: word,
        );
      }
      for (final (word, data) in [
        ('-1', () => DataLexer(wordCharacters: '-', words: _one('-1'))),
        ('rem', () => DataLexer(lineComments: ['rem'], words: _one('rem'))),
        (
          r'$x',
          () => DataLexer(
            wordCharacters: r'$',
            lineComments: [r'$'],
            words: _one(r'$x'),
          ),
        ),
        ('a※', () => DataLexer(lineComments: ['※'], words: _one('a※'))),
      ]) {
        expect(data, _refuses(word), reason: word);
      }
      // Another case of a word does not make it pass a marker of signs.
      expect(
        () => DataLexer(
          wordCharacters: r'$',
          lineComments: [r'$'],
          words: _one(r'$x'),
          caseless: true,
        ),
        _refuses(r'$x'),
      );
      // These can match.
      DataLexer(lineComments: ['rem'], words: _one('remove'));
      DataLexer(
        lineComments: ['REM'],
        words: _one('rem'),
        caseless: true,
      );
      expect(
        () => DataLexer(
          words: {
            TokenKind.keyword: ['If'],
            TokenKind.type: ['if'],
          },
          caseless: true,
        ),
        _refuses('if'),
      );
    });

    test('escape and word characters', () {
      for (final escape in ['', r'\\', ' ', '\n', '\uD800']) {
        expect(() => DataLexer(escape: escape), _refuses(escape));
      }
      expect(
        () => DataLexer(
          strings: const [StringDelimiter("'")],
          escape: "'",
        ),
        _refuses("'"),
      );
      for (final units in ['- ', '\n']) {
        expect(() => DataLexer(wordCharacters: units), _refuses(units));
      }
    });
  });

  group('skipLine', () {
    test('reads the sign of an exponent as part of the number', () {
      for (final marker in ['-', '+', '-5']) {
        final lexer = DataLexer(
          lineComments: [marker],
          strings: const [StringDelimiter('`', multiline: true)],
        );
        final states = StateTable();
        final line = '1e${marker[0]}5 `';
        final full = lexer.lexLine(TokenScanner(line, states), StateId.root);
        final skip = TokenScanner(line, states)..skipTokens = true;
        expect(lexer.skipLine(skip, StateId.root), full, reason: line);
        expect(full.isRoot, isFalse, reason: line);
      }
    });

    test('ends in the state of lexLine for any data and text', () {
      final rng = Random(7);
      var made = 0;
      var jumping = 0;
      while (made < 1500) {
        final lexer = _randomLexer(rng);
        if (lexer == null) {
          continue;
        }
        made++;
        for (var n = 0; n < 8; n++) {
          final source = [
            for (var i = rng.nextInt(40); i > 0; i--)
              _chunks[rng.nextInt(_chunks.length)],
          ].join();
          final states = StateTable();
          final full = TokenScanner('', states);
          final skip = TokenScanner('', states)..skipTokens = true;
          var state = StateId.root;
          for (final line in source.split('\n')) {
            full.reset(line);
            skip.reset(line);
            final next = lexer.lexLine(full, state);
            final skipped = lexer.skipLine(skip, state);
            if (next != skipped) {
              fail('data $made: ${jsonEncode(line)} of ${jsonEncode(source)}');
            }
            if (next != state) {
              jumping++;
            }
            state = next;
          }
        }
      }
      // The texts open and close things.
      expect(jumping, greaterThan(500));
    });
  });

  group('a guest of brackets', () {
    test('ends at the bracket that it did not open', () {
      final lexer = DataLexer(strings: const [StringDelimiter('"')]);
      for (final (open, close) in [('{', '}'), ('(', ')'), ('[', ']')]) {
        final line = 'a $open "$close" $close b $close c';
        for (final skip in [false, true]) {
          final scanner = TokenScanner(line)..skipTokens = skip;
          final ended = scanner.embedBalanced(
            lexer,
            BalancedEmbedExit(
              openChar: open.codeUnitAt(0),
              closeChar: close.codeUnitAt(0),
            ),
            skip: skip,
          );
          expect(ended, isTrue, reason: '$line skip: $skip');
          expect(scanner.pos, line.lastIndexOf(close), reason: line);
        }
      }
    });
  });

  group('a long line', () {
    test('of names that markers cut takes linear time', () {
      final language = _language(
        DataLexer(strings: const [StringDelimiter('«', close: '»')]),
      );
      for (final size in [30000, 60000]) {
        final line = 'a«»' * (size ~/ 3);
        final clock = Stopwatch()..start();
        for (var i = 0; i < 10; i++) {
          language.highlight(line);
        }
        // Reading each name to the end of the line takes seconds here.
        expect(clock.elapsedMilliseconds, lessThan(1500), reason: '$size');
      }
    });

    test('of openers takes linear time', () {
      final language = _language(
        DataLexer(
          lineComments: ['--'],
          blockComments: [
            (open: '{-', close: '-}'),
            (open: '«', close: '»'),
          ],
          strings: const [StringDelimiter("'", multiline: true)],
          nestedComments: true,
          wordCharacters: '-',
        ),
      );
      for (final unit in ['{-', '{', '-', "'", r"'\", '«', 'a«', 'a:', '://']) {
        for (final size in [30000, 60000]) {
          final line = unit * (size ~/ unit.length);
          for (final skip in [false, true]) {
            final scanner = TokenScanner(line)..skipTokens = skip;
            final clock = Stopwatch()..start();
            for (var i = 0; i < 10; i++) {
              scanner.reset(line);
              skip
                  ? language.lexer.skipLine(scanner, StateId.root)
                  : language.lexer.lexLine(scanner, StateId.root);
            }
            // Reading on to the end of the line takes seconds here.
            expect(
              clock.elapsedMilliseconds,
              lessThan(1500),
              reason: '$unit $size skip: $skip',
            );
          }
        }
      }
    });
  });

  group('the generic language', () {
    test('colors strings, numbers, comments, calls, and words', () {
      expect(_line(genericLanguage, 'IF x = f("a", 0xFF) then null // c'), [
        'keyword:IF',
        'operator:=',
        'function:f',
        'punctuation:(',
        'string:"a"',
        'punctuation:,',
        'number:0xFF',
        'punctuation:)',
        'keyword:then',
        'constant:null',
        'comment:// c',
      ]);
    });

    test("opens no string at the apostrophe of don't", () {
      for (final text in ["don't stop", "it's the dogs' bones", "x' = y'"]) {
        expect(
          _line(genericLanguage, text).where((r) => r.startsWith('string')),
          isEmpty,
          reason: text,
        );
      }
      expect(_line(genericLanguage, "c = 'a'"), ['operator:=', "string:'a'"]);
    });

    test('ends a string at the end of its line', () {
      expect(_runs(genericLanguage, '"open\nif'), [
        ['string:"open'],
        ['keyword:if'],
      ]);
      expect(_runs(genericLanguage, '"""a\nif\n""" if')[1], ['string:if']);
      expect(_runs(genericLanguage, 'put(""""); x\nif')[1], ['keyword:if']);
    });

    test('takes no color, issue, URL, or operator for a comment', () {
      for (final text in [
        'color: #fff;',
        'see #12',
        'https://a.b',
        'i--;',
        'f(i--)',
        'for (;;) x();',
        'a; b',
      ]) {
        expect(
          _line(genericLanguage, text).where((r) => r.startsWith('comment')),
          isEmpty,
          reason: text,
        );
      }
    });

    test('knows the common comments', () {
      for (final text in [
        '// a',
        '# a',
        '## a',
        '#!/bin/sh',
        '#----',
        '-- a',
        '-----',
        ';; a',
        ';;; a',
        '/* a */',
        '<!-- a -->',
      ]) {
        expect(_line(genericLanguage, text), ['comment:$text'], reason: text);
      }
    });

    test('is found by its name and claims no file', () {
      final registry = LanguageRegistry.standard;
      expect(registry.named('GENERIC'), same(genericLanguage));
      // A Markdown fence finds it too.
      final fenced = markdownLanguage.highlight('```generic\nif\n```');
      expect(fenced.runsOf(1).first.kind, TokenKind.keyword);
      expect(registry.forFile('a.unknown'), same(Language.plain));
      expect(registry.forFile('generic'), same(Language.plain));
      expect(registry.named('unknown'), same(Language.plain));
      expect(genericLanguage.aliases, isEmpty);
      expect(genericLanguage.extensions, isEmpty);
      expect(genericLanguage.fileNames, isEmpty);
      expect(genericLanguage.filePrefixes, isEmpty);
      expect(genericLanguage.interpreters, isEmpty);
    });
  });
}

Map<TokenKind, List<String>> _one(String word) => {
  TokenKind.keyword: [word],
};

const _markers = [
  '//', '///', '#', '--', '--[[', ']]', '{-', '-}', '/*', '*/', '(*', '*)', //
  '"', "'", '"""', '`', 'rem', 'r"', 'x', '«', '»', '※', '🚀', ';', '.', '..',
  '-', '+', '-1', '(', ')', '{', '}', '[', ']', r'$', '=begin', ':', r'\', '1',
  '#\t', 'a ', '\x00',
];

const List<String> _chunks = [
  ..._markers,
  ' ', '  ', '\t', '\n', '\n', '\n', '\r', '\r\n', 'a', 'e', 'б', '_', //
  '0', '12', '1e-', '0x', '.5', '\uD83D', '\uDE80', 'if', 'если', r'\\', '!',
];

String _pick(Random rng) => _markers[rng.nextInt(_markers.length)];

/// A lexer of random data, or `null` if the data is refused.
DataLexer? _randomLexer(Random rng) {
  // Half of the data keeps to punctuation, where skipLine may jump.
  const punctuation = [
    '//', '#', '--', '/*', '*/', '{-', '-}', '(*', '*)', '"', "'", '"""', //
    ';', ':', '`', '{', '}', '[', ']', '(', ')', ']]', '--[[', '-', '+',
  ];
  final plain = rng.nextBool();
  String marker() =>
      plain ? punctuation[rng.nextInt(punctuation.length)] : _pick(rng);
  DataLexer make() => DataLexer(
    words: {
      TokenKind.keyword: ['if', 'если', if (rng.nextBool()) 'a'],
    },
    caseless: rng.nextBool(),
    lineComments: [for (var i = rng.nextInt(3); i > 0; i--) marker()],
    blockComments: [
      for (var i = rng.nextInt(3); i > 0; i--)
        (open: marker(), close: marker()),
    ],
    nestedComments: rng.nextBool(),
    strings: [
      for (var i = rng.nextInt(4); i > 0; i--)
        StringDelimiter(
          marker(),
          close: rng.nextBool() ? marker() : null,
          multiline: rng.nextBool(),
          raw: rng.nextBool(),
        ),
    ],
    escape: const [null, r'\', '^', '!'][rng.nextInt(4)],
    wordCharacters: plain
        ? const ['', "'", r'$@'][rng.nextInt(3)]
        : const ['', "'", '-', r'$.', '+-(:/#'][rng.nextInt(5)],
    functionCalls: rng.nextBool(),
  );
  try {
    return make();
    // Refused data is an ArgumentError, and there is nothing else to ask.
    // ignore: avoid_catching_errors
  } on ArgumentError {
    return null;
  }
}
