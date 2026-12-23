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

/// Checks that `skipLine` and `lexLine` carry the same state through [source].
void _skips(Language language, String source) {
  final states = StateTable();
  final full = TokenScanner('', states);
  final skip = TokenScanner('', states)..skipTokens = true;
  var state = StateId.root;
  var first = true;
  for (final line in source.split('\n')) {
    full.reset(line, first: first);
    skip.reset(line, first: first);
    final next = language.lexer.lexLine(full, state);
    expect(language.lexer.skipLine(skip, state), next, reason: line);
    state = next;
    first = false;
  }
}

void main() {
  test('finds the four languages by name, alias, and file', () {
    final registry = LanguageRegistry.standard;
    for (final (language, names, files) in [
      (solidityLanguage, ['solidity', 'sol'], ['a.sol']),
      (juliaLanguage, ['julia', 'jl'], ['a.jl']),
      (
        clojureLanguage,
        ['clojure', 'clj', 'cljs', 'edn'],
        ['a.clj', 'a.cljs', 'a.cljc', 'deps.edn', 'a.bb'],
      ),
      (erlangLanguage, ['erlang', 'erl'], ['a.erl', 'a.hrl', 'a.escript']),
    ]) {
      for (final name in names) {
        expect(registry.byName(name), same(language), reason: name);
      }
      for (final file in files) {
        expect(registry.forFile(file), same(language), reason: file);
      }
    }
  });

  group('solidity', () {
    test('sized types, units, and documentation', () {
      expect(_line(solidityLanguage, 'uint256 a; bytes32 b; int8 c;'), [
        'type:uint256',
        'punctuation:;',
        'type:bytes32',
        'punctuation:;',
        'type:int8',
        'punctuation:;',
      ]);
      expect(_line(solidityLanguage, 'x = 1 ether;'), [
        'operator:=',
        'number:1',
        'keyword:ether',
        'punctuation:;',
      ]);
      expect(_line(solidityLanguage, '/// @title A'), [
        'docComment:/// @title A',
      ]);
    });

    test('prefixed literals', () {
      expect(_line(solidityLanguage, 'f(hex"00", unicode"é")'), [
        'function:f',
        'punctuation:(',
        'string:hex"00"',
        'punctuation:,',
        'string:unicode"é"',
        'punctuation:)',
      ]);
    });
  });

  group('julia', () {
    test('nested comments', () {
      const source = '#= a #= b =#\nstill =# x = 1';
      expect(_runs(juliaLanguage, source)[1], [
        'comment:still =#',
        'operator:=',
        'number:1',
      ]);
      _skips(juliaLanguage, source);
    });

    test('interpolation over lines and nested strings', () {
      const source = '"a \$b \$(f("\$(g(1))",\n  2)) c" + 3';
      final runs = _runs(juliaLanguage, source);
      expect(
        runs[0],
        containsAll([r'variable:$b', r'interpolation:$(', 'function:g']),
      );
      expect(runs[1], [
        'number:2',
        'punctuation:)',
        'interpolation:)',
        'string: c"',
        'operator:+',
        'number:3',
      ]);
      _skips(juliaLanguage, source);
    });

    test('triple quotes, commands, and prefixed literals', () {
      const source = '"""\n" \$x\n""" ; `ls \$d`; r"\\d\$" ; raw"\$y"';
      final runs = _runs(juliaLanguage, source);
      expect(runs[1], ['string:" ', r'variable:$x']);
      expect(runs[2], [
        'string:"""',
        'punctuation:;',
        'string:`ls ',
        r'variable:$d',
        'string:`',
        'punctuation:;',
        r'string:r"\d$"',
        'punctuation:;',
        r'string:raw"$y"',
      ]);
      _skips(juliaLanguage, source);
    });

    test('a quote after a value transposes', () {
      expect(_line(juliaLanguage, "A' * b[1]' * f(x)'"), [
        'type:A',
        "operator:'",
        'operator:*',
        'punctuation:[',
        'number:1',
        'punctuation:]',
        "operator:'",
        'operator:*',
        'function:f',
        'punctuation:(',
        'punctuation:)',
        "operator:'",
      ]);
      expect(_line(juliaLanguage, "a'*'"), ["operator:'*'"]);
      expect(_line(juliaLanguage, r"['a':'z', '\n', '#']"), [
        'punctuation:[',
        "string:'a'",
        'punctuation::',
        "string:'z'",
        'punctuation:,',
        "string:'",
        r'escape:\n',
        "string:'",
        'punctuation:,',
        "string:'#'",
        'punctuation:]',
      ]);
    });

    test('symbols, macros, names, and numbers', () {
      expect(_line(juliaLanguage, '@time push!(xs, :a, x[1:n], T::Int)'), [
        'macro:@time',
        'function:push!',
        'punctuation:(',
        'punctuation:,',
        'constant::a',
        'punctuation:,',
        'punctuation:[',
        'number:1',
        'punctuation::',
        'punctuation:],',
        'type:T',
        'operator:::',
        'type:Int',
        'punctuation:)',
      ]);
      expect(_line(juliaLanguage, 'a!=b ≤ 2im + 0x1F + 1_000 + 2x'), [
        'operator:!=',
        'operator:≤',
        'number:2im',
        'operator:+',
        'number:0x1F',
        'operator:+',
        'number:1_000',
        'operator:+',
        'number:2',
      ]);
      expect(_line(juliaLanguage, '1.f0 1. 1..2'), [
        'number:1.f0',
        'number:1.',
        'number:1',
        'punctuation:.',
        'number:.2',
      ]);
    });
  });

  group('clojure', () {
    test('the head of a list and the name of a definition', () {
      expect(_line(clojureLanguage, '(defn ok? [x] (when (f! x) a/b))'), [
        'punctuation:(',
        'keyword:defn',
        'function:ok?',
        'punctuation:[',
        'punctuation:]',
        'punctuation:(',
        'keyword:when',
        'punctuation:(',
        'function:f!',
        'punctuation:)',
        'namespace:a',
        'operator:/',
        'punctuation:))',
      ]);
    });

    test('keywords, characters, and reader marks', () {
      expect(_line(clojureLanguage, r"::a/b \; \newline '~@x # ; c"), [
        'constant:::a/b',
        r'string:\;',
        r'string:\newline',
        "operator:'~@",
        'punctuation:#',
        'comment:; c',
      ]);
    });

    test('strings and patterns over lines', () {
      const source = '"a ; \\" (\nb" #"c\nd" 1';
      expect(_runs(clojureLanguage, source), [
        ['string:"a ; ', r'escape:\"', 'string: ('],
        ['string:b"', 'string:#"c'],
        ['string:d"', 'number:1'],
      ]);
      _skips(clojureLanguage, source);
    });

    test('#_ greys one form', () {
      const source = '#_(a [")"\n \\) ; )\n b]) c\n#_\n\nd e #_#{1} f';
      final runs = _runs(clojureLanguage, source);
      expect(runs[0], ['comment:#_(a [")"']);
      expect(runs[1], [r'comment: \) ; )']);
      expect(runs[2], ['comment: b])']);
      expect(runs[5], ['comment:d', 'comment:#_#{1}']);
      _skips(clojureLanguage, source);
      expect(_line(clojureLanguage, '#_#_ a b'), ['comment:#_#_ a']);
      _skips(clojureLanguage, 'x#_ "\n##_ "\n\\a#_ "\n');
    });
  });

  group('erlang', () {
    test('atoms, variables, records, and calls', () {
      expect(_line(erlangLanguage, "f(X, _Y) -> m:g(ok, 'A b', #r{})."), [
        'function:f',
        'punctuation:(',
        'variable:X',
        'punctuation:,',
        'variable:_Y',
        'punctuation:)',
        'operator:->',
        'namespace:m',
        'punctuation::',
        'function:g',
        'punctuation:(',
        'constant:ok',
        'punctuation:,',
        "constant:'A b'",
        'punctuation:,',
        'punctuation:#',
        'type:r',
        'punctuation:{}).',
      ]);
    });

    test('characters, macros, bases, and attributes', () {
      expect(_line(erlangLanguage, r'-define(A, [$%, $", $\n, 16#FF, ?A]).'), [
        'annotation:-define',
        'punctuation:(',
        'variable:A',
        'punctuation:,',
        'punctuation:[',
        r'string:$%',
        'punctuation:,',
        r'string:$"',
        'punctuation:,',
        r'string:$',
        r'escape:\n',
        'punctuation:,',
        'number:16#FF',
        'punctuation:,',
        'macro:?A',
        'punctuation:]).',
      ]);
    });

    test('EDoc runs through the %% lines that follow a tag', () {
      const source = '%% @doc A\n%% more\n% not\n%% plain';
      expect(_runs(erlangLanguage, source), [
        ['docComment:%% @doc A'],
        ['docComment:%% more'],
        ['comment:% not'],
        ['comment:%% plain'],
      ]);
      _skips(erlangLanguage, source);
    });

    test('strings over lines, triple quotes, and documentation', () {
      const source = '-doc """\n" % x\n""".\nX = """\n  y "\n  """, "a ~p\nb".';
      final runs = _runs(erlangLanguage, source);
      expect(runs[1], ['docComment:" % x']);
      expect(runs[2], ['docComment:"""', 'punctuation:.']);
      expect(runs[5], [
        'string:  """',
        'punctuation:,',
        'string:"a ',
        'escape:~p',
      ]);
      expect(runs[6], ['string:b"', 'punctuation:.']);
      _skips(erlangLanguage, source);
    });
  });
}
