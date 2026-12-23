/// Regression tests for the faults the first consumer found in 0.1.0.
library;

import 'dart:convert';
import 'dart:math';

import 'package:glaze/lexer.dart';
import 'package:test/test.dart';

Language _lang(String name) => LanguageRegistry.standard.byName(name)!;

/// Lexes [source] line by line, checking that `skipLine` and the ASCII byte
/// path agree with `lexLine`, and returns the runs of one kind per line.
List<List<(TokenKind, String)>> _lex(String name, String source) {
  final lexer = _lang(name).lexer;
  final states = StateTable();
  final full = TokenScanner('', states);
  final skip = TokenScanner('', states)..skipTokens = true;
  final bytes = TokenScanner('', states);
  var state = StateId.root;
  final out = <List<(TokenKind, String)>>[];
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    full.reset(line, first: i == 0);
    skip.reset(line, first: i == 0);
    final next = lexer.lexLine(full, state);
    expect(
      lexer.skipLine(skip, state),
      next,
      reason: '$name skipLine, line $i of:\n$source',
    );
    final tokens = [for (final t in full.tokens()) (t.kind, t.text)];
    expect(
      tokens.map((t) => t.$2).join(),
      line,
      reason: '$name covers: $line',
    );
    if (line.codeUnits.every((c) => c < 128)) {
      final encoded = utf8.encode(line);
      bytes.resetAsciiBytes(encoded, 0, encoded.length, first: i == 0);
      expect(lexer.lexLine(bytes, state), next, reason: '$name bytes: $line');
    }
    final runs = <(TokenKind, String)>[];
    for (final (kind, text) in tokens) {
      if (runs.isNotEmpty && runs.last.$1 == kind) {
        runs.last = (kind, runs.last.$2 + text);
      } else {
        runs.add((kind, text));
      }
    }
    out.add(runs);
    state = next;
  }
  return out;
}

/// The texts of [kind] on [line] of [source].
List<String> _of(String name, TokenKind kind, String source, [int line = 0]) =>
    [
      for (final (k, text) in _lex(name, source)[line])
        if (k == kind) text,
    ];

/// Checks that the line after [source] is lexed as code.
void _expectCode(String name, String source, {String after = 'zz = 1'}) {
  final kinds = _lex(name, '$source\n$after').last.map((t) => t.$1);
  expect(kinds, contains(TokenKind.number), reason: source);
  for (final kind in [TokenKind.string, TokenKind.regex, TokenKind.comment]) {
    expect(kinds, isNot(contains(kind)), reason: source);
  }
}

/// Lexes random texts made of [marks], for the checks that [_lex] makes.
void _fuzz(String name, List<String> marks) {
  final random = Random(20);
  for (var i = 0; i < 4000; i++) {
    final source = [
      for (var j = random.nextInt(30); j > 0; j--)
        marks[random.nextInt(marks.length)],
    ].join();
    _lex(name, source);
  }
}

void main() {
  group('bash case patterns', () {
    String source(String pattern) => 'case x in\n  $pattern) ;;\nesac';

    test('colour a string anywhere in a pattern', () {
      const strings = {
        '*"a"*': ['"a"'],
        "*'a'": ["'a'"],
        "a'b'": ["'b'"],
        '"a"*': ['"a"'],
        "*')'*|'|'b": ["')'", "'|'"],
        "a'b'|\"c\"d": ["'b'", '"c"'],
        '@(a|"b c")': ['"b c"'],
      };
      for (final MapEntry(key: pattern, value: expected) in strings.entries) {
        expect(
          _of('bash', TokenKind.string, source(pattern), 1),
          expected,
          reason: pattern,
        );
        _expectCode('bash', source(pattern), after: 'zz=1');
      }
    });

    test('colour substitutions, variables, escapes, and extglob', () {
      const line = r'*$x${y}@(a|"b")\"*';
      expect(_of('bash', TokenKind.variable, source(line), 1), [r'$x${y}']);
      expect(_of('bash', TokenKind.escape, source(line), 1), [r'\"']);
      expect(_of('bash', TokenKind.function, source(line), 1), isEmpty);
      final substitution = source(r'*$(echo ")")*');
      expect(_of('bash', TokenKind.string, substitution, 1), ['")"']);
      expect(_of('bash', TokenKind.function, substitution, 1), ['echo']);
      expect(_of('bash', TokenKind.operator, substitution, 1), [';;']);
      _expectCode('bash', substitution, after: 'zz=1');
      expect(
        _of('bash', TokenKind.function, source('+(a|@(b|c))'), 1),
        isEmpty,
      );
    });

    test('end where they did', () {
      // `#` after `|` is a comment to a shell, which leaves no pattern open.
      _expectCode('bash', 'a|#b) ;;', after: 'zz=1');
      _expectCode('bash', r'a$x|#b) ;;', after: 'zz=1');
      _expectCode('bash', 'esac) ;;', after: 'zz=1');
      _expectCode('bash', "a|\n'b') ;;", after: 'zz=1');
      const guest =
          r'y=$(case x in'
          '\n  *"a"*|\'b)\') ;;\nesac)';
      expect(_of('bash', TokenKind.string, guest, 1), ['"a"', "'b)'"]);
      _expectCode('bash', guest, after: 'zz=1');
      // A string of two lines inside a substitution of a pattern.
      const long = 'case x in\n  *\$(echo "a\nb)")*) c ;;\nesac';
      expect(_of('bash', TokenKind.string, long, 2), ['b)"']);
      expect(_of('bash', TokenKind.function, long, 2), ['c']);
      _expectCode('bash', long, after: 'zz=1');
    });

    test('skipLine agrees', () {
      _fuzz('bash', const [
        'case ', ' in ', 'esac', '*', 'a', ' ', '\n', '"', "'", r'\', //
        r'$', r'$(', r'${', '(', ')', '@(', '!(', '|', ';;', '#', '`', '}',
        '=', '<<E', 'E',
      ]);
    });
  });

  group('groovy slashy strings', () {
    test('are regex, with their escapes and templates', () {
      expect(_of('groovy', TokenKind.regex, r'def re = ~/\d+ "x/'), [
        r'/\d+ "x/',
      ]);
      const line = r'x = /a\/b$c ${d / e}$/';
      expect(_of('groovy', TokenKind.regex, line), ['/a', 'b', ' ', r'$/']);
      expect(_of('groovy', TokenKind.escape, line), [r'\/']);
      expect(_of('groovy', TokenKind.variable, line), [r'$c']);
      _expectCode('groovy', line);
    });

    test('dollar-slashy ones are strings', () {
      const line = r"def s = $/ it's $x / \ $$ $/ ${y} /$";
      expect(_of('groovy', TokenKind.escape, line), [r'$$', r'$/']);
      expect(_of('groovy', TokenKind.variable, line), [r'$x']);
      expect(_of('groovy', TokenKind.string, line).first, r"$/ it's ");
      expect(_of('groovy', TokenKind.string, line).last, r' /$');
      expect(_of('groovy', TokenKind.operator, line), ['=']);
      _expectCode('groovy', line);
    });

    test('run over several lines', () {
      const slashy = 'p = ~/(?x)\n  "a" \$b\n/\nzz = 1';
      expect(_of('groovy', TokenKind.regex, slashy, 1), ['  "a" ']);
      expect(_of('groovy', TokenKind.variable, slashy, 1), [r'$b']);
      _expectCode('groovy', 'p = ~/(?x)\n  "a"\n/');
      const end = "p = /\n  it's\n/";
      expect(_of('groovy', TokenKind.regex, end, 1), ["  it's"]);
      _expectCode('groovy', end);
      const dollar = 's = \$/\n  "a /\n/\$';
      expect(_of('groovy', TokenKind.string, dollar, 1), ['  "a /']);
      _expectCode('groovy', dollar);
    });

    test('are told from divisions', () {
      for (final line in [
        'n = a / b / c',
        'n = (x) / 2 + (y) / 3',
        'n = list[0] / n / 2',
        'n = i++ / 2 + i-- / 2',
        'n = 4 / 2 / 1',
        'n = "a" / 2 / 1',
        'n = x.in / 2 / 1',
        r'n = price$/2 / 1',
        'n = a /* c */ / 2 / 1',
        'n = { } / 2 / 1',
        '  / 2 / 1',
      ]) {
        expect(_of('groovy', TokenKind.regex, line), isEmpty, reason: line);
        expect(_of('groovy', TokenKind.string, line), [
          if (line.contains('"')) '"a"',
        ], reason: line);
      }
      for (final line in [
        'return /a b/',
        'case /a b/:',
        'x ==~ /a b/',
        'f(/a b/, [/c/])',
        '/a b/.matcher(s)',
      ]) {
        expect(
          _of('groovy', TokenKind.regex, line).first,
          anyOf('/a b/', '/c/'),
          reason: line,
        );
      }
    });

    test('do not open where nothing closes them', () {
      for (final line in [
        'x = /abc',
        'x = / 2',
        r'x = /a ${b / c}',
        r'x = /a\/',
        'x = /first',
        '/', // what closes the string above
        '  b|/',
        'x */',
        r'split /.*$/',
        '=/=/=/=/x = /y',
      ]) {
        _expectCode('groovy', line);
      }
    });

    test('leave Java, Kotlin, and Scala as they were', () {
      for (final name in ['java', 'kotlin', 'scala']) {
        expect(_of(name, TokenKind.regex, 'x = /a/'), isEmpty, reason: name);
        _expectCode(name, 'x = /\ny = ~/a');
      }
    });

    test('skipLine agrees', () {
      _fuzz('groovy', const [
        '/', r'$', r'$/', r'/$', r'$$', r'\', '~', '=', '(', ')', '{', //
        '}', r'${', '"', '"""', "'", 'a', ' ', '\n', '*', '+', 'return ',
      ]);
    });
  });

  group('markdown code inside other marks', () {
    test('is code', () {
      const sources = {
        '**a `code` b** and `code`': ['`code`', '`code`'],
        '*i `c` i*': ['`c`'],
        '___b `c`___': ['`c`'],
        '**a `b` c `d` e**': ['`b`', '`d`'],
        '**`c`**': ['`c`'],
        '**a `**` b**': ['`**`'],
        '# H `c` h': ['`c`'],
        '[l `c` l](u`v`)': ['`c`'],
        '![`c`][r]': ['`c`'],
        '[`c`]: u': ['`c`'],
        '**``a ` b``**': ['``a ` b``'],
        // An earlier opener of the same length as a lone backtick.
        '*a `b` c ` d': ['`b`'],
        '**a `b` c** ` d `': ['`b`', '` d `'],
      };
      for (final MapEntry(key: source, value: expected) in sources.entries) {
        expect(
          _of('markdown', TokenKind.markupCode, source),
          expected,
          reason: source,
        );
      }
      expect(_of('markdown', TokenKind.markupBold, '**a `code` b**'), [
        '**a ',
        ' b**',
      ]);
    });

    test('a mark inside code closes nothing', () {
      expect(_of('markdown', TokenKind.markupItalic, '*a `b* c`'), isEmpty);
      expect(_of('markdown', TokenKind.markupCode, '*a `b* c`'), ['`b* c`']);
    });

    test('an unclosed backtick or an escaped one is text', () {
      for (final source in ['**a ` b**', r'**a \`b\` c**']) {
        expect(
          _of('markdown', TokenKind.markupCode, source),
          isEmpty,
          reason: source,
        );
        expect(
          _of('markdown', TokenKind.markupBold, source),
          isNotEmpty,
          reason: source,
        );
      }
    });

    test('a long line of marks takes linear time', () {
      final watch = Stopwatch()..start();
      for (final unit in ['**a `b` ', '` `` *', '*`a* ', '[`](` ']) {
        _lang('markdown').highlight(unit * 20000);
      }
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('skipLine agrees', () {
      _fuzz('markdown', const [
        '`', '``', '```', '*', '**', '_', '# ', '[', ']', '(', ')', //
        r'\', '<!--', '-->', '|', '> ', '- ', ' ', 'a', '\n',
      ]);
    });
  });

  group('C# shebang', () {
    const bang = '#!/usr/bin/env dotnet-script';

    test('is a comment on the first line only', () {
      expect(_of('csharp', TokenKind.comment, '$bang\nvar a = 1;'), [bang]);
      expect(_of('csharp', TokenKind.comment, 'a();\n$bang', 1), isEmpty);
    });

    test('skipLine agrees', () {
      _fuzz('csharp', const ['#!', '#', '!', '/', '*', '"', ' ', 'a', '\n']);
    });
  });

  group('Kotlin shebang', () {
    const bang = '#!/usr/bin/env kotlin';

    test('is a comment on the first line only', () {
      expect(_of('kotlin', TokenKind.comment, '$bang\nval a = 1'), [bang]);
      expect(_of('kotlin', TokenKind.comment, 'a()\n$bang', 1), isEmpty);
    });

    test('skipLine agrees', () {
      _fuzz('kotlin', const ['#!', '#', '!', '/', '*', '"', ' ', 'a', '\n']);
    });
  });

  group('C++ modules', () {
    test('module and import start a directive', () {
      const keywords = {
        'export module a;': ['export', 'module'],
        'module;': ['module'],
        'module :private;': ['module', 'private'],
        'module a.b:c;': ['module'],
        '  import b;': ['import'],
        'export import :part;': ['export', 'import'],
        'import "h.h";': ['import'],
        'import <vector>;': ['import'],
        'import<vector>;': ['import'],
      };
      for (final MapEntry(key: source, value: expected) in keywords.entries) {
        expect(
          _of('cpp', TokenKind.keyword, source),
          expected,
          reason: source,
        );
      }
      expect(_of('cpp', TokenKind.string, 'import <vector>;'), ['<vector>']);
      expect(_of('cpp', TokenKind.string, 'import <a/*>;'), ['<a/*>']);
    });

    test('are names elsewhere', () {
      for (final source in [
        'import(x);',
        'import<int>(x);',
        'module.name = 1;',
        'module = 1;',
        'module::x();',
        'auto import = f();',
        'int module;',
        'x(); import y;',
        'importer y;',
        'exports import y;',
        'module"a";',
      ]) {
        final keywords = _of('cpp', TokenKind.keyword, source);
        expect(keywords, isNot(contains('import')), reason: source);
        expect(keywords, isNot(contains('module')), reason: source);
      }
    });

    test('C has neither', () {
      expect(_of('c', TokenKind.keyword, 'import b;'), isEmpty);
      expect(_of('c', TokenKind.keyword, 'module;'), isEmpty);
    });

    test('skipLine agrees', () {
      _fuzz('cpp', const [
        'export ', 'import', 'module', '<', '>', '/', '*', '"', ';', ':', //
        ' ', 'a', '\n', '(', '#', r'\',
      ]);
    });
  });

  group('lua doc comments', () {
    test('take three dashes', () {
      for (final line in ['--- doc', '---@param x number', '---', 'a() ---b']) {
        expect(
          _of('lua', TokenKind.docComment, line).join(),
          line.substring(line.indexOf('---')),
          reason: line,
        );
      }
      for (final line in ['-- note', '----', '-------- x', '--[[ c ]]']) {
        expect(_of('lua', TokenKind.docComment, line), isEmpty, reason: line);
        expect(_of('lua', TokenKind.comment, line), [line], reason: line);
      }
    });

    test('skipLine agrees', () {
      _fuzz('lua', const ['-', '--', '[', ']', '=', '"', ' ', 'a', '\n']);
    });
  });

  test('names that had no language', () {
    final registry = LanguageRegistry.standard;
    expect(registry.forFile('a.ksh').name, 'bash');
    for (final (name, language) in [
      ('ksh', 'bash'),
      ('shellscript', 'bash'),
      ('rockspec', 'lua'),
    ]) {
      expect(registry.byName(name)?.name, language, reason: name);
    }
    for (final (interpreter, language) in [
      ('kotlin', 'kotlin'),
      ('groovy', 'groovy'),
      ('dotnet-script', 'csharp'),
    ]) {
      expect(
        registry.forFile('run', firstLine: '#!/usr/bin/env $interpreter').name,
        language,
        reason: interpreter,
      );
    }
  });
}
