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

/// The kind of the run that holds the first [part] of each line that has it.
List<String> _kinds(Language language, String source, String part) {
  final code = language.highlight(source);
  return [
    for (var i = 0; i < code.lineCount; i++)
      if (code.lineText(i).indexOf(part) case final at && >= 0)
        // A plain run at the end of a line is not listed.
        code
                .runsOf(i)
                .where((run) => run.start <= at && at < run.end)
                .firstOrNull
                ?.kind
                .name ??
            'plain',
  ];
}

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
  test('a CRLF blank line ends math', () {
    expect(_kinds(latexLanguage, '\$x\r\n\r\ny', 'y'), ['plain']);
  });

  test('finds the three languages by name, alias, and file', () {
    final registry = LanguageRegistry.standard;
    for (final (language, names, files) in [
      (
        latexLanguage,
        ['latex', 'tex', 'LaTeX'],
        ['a.tex', 'a.sty', 'a.cls', 'a.ltx'],
      ),
      (nginxLanguage, ['nginx'], ['nginx.conf', '/etc/nginx/nginx.conf']),
      (batchLanguage, ['batch', 'bat', 'cmd'], ['a.bat', 'A.CMD']),
    ]) {
      for (final name in names) {
        expect(registry.byName(name), same(language), reason: name);
      }
      for (final file in files) {
        expect(registry.forFile(file), same(language), reason: file);
      }
    }
    expect(registry.forFile('site.conf'), same(Language.plain));
    expect(registry.forFile('refs.bib'), same(Language.plain));
  });

  group('latex', () {
    test('commands, structure, environments, and options', () {
      expect(_line(latexLanguage, r'\documentclass[11pt]{article}'), [
        r'keyword:\documentclass',
        'punctuation:[',
        'number:11pt',
        'punctuation:]{',
        'namespace:article',
        'punctuation:}',
      ]);
      expect(_line(latexLanguage, r'\begin{itemize} \item~\LaTeX{}'), [
        r'keyword:\begin',
        'punctuation:{',
        'type:itemize',
        'punctuation:}',
        r'keyword:\item',
        'operator:~',
        r'function:\LaTeX',
        'punctuation:{}',
      ]);
      expect(_line(latexLanguage, r'\includegraphics[width=3cm]{a_b}'), [
        r'function:\includegraphics',
        'punctuation:[',
        'attribute:width',
        'operator:=',
        'number:3cm',
        'punctuation:]{',
        'string:a_b',
        'punctuation:}',
      ]);
      expect(_line(latexLanguage, r'a & #1 \\ ##2'), [
        'operator:&',
        'variable:#1',
        r'escape:\\',
        'variable:##2',
      ]);
    });

    test('section titles go on over lines', () {
      expect(_runs(latexLanguage, '\\section*[s]{A {b}\n\\emph{c}} d'), [
        [
          r'keyword:\section*',
          'punctuation:[',
          'markupHeading:s',
          'punctuation:]{',
          'markupHeading:A ',
          'punctuation:{',
          'markupHeading:b',
          'punctuation:}',
        ],
        [
          r'function:\emph',
          'punctuation:{',
          'markupHeading:c',
          'punctuation:}}',
        ],
      ]);
      expect(_kinds(latexLanguage, '\\section{open\n\nword', 'word'), [
        'plain',
      ]);
    });

    test('math over lines, and what closes it', () {
      for (final (open, close) in [
        (r'$', r'$'),
        (r'$$', r'$$'),
        (r'\(', r'\)'),
        (r'\[', r'\]'),
        (r'\begin{equation}', r'\end{equation}'),
        (r'\begin{align*}', r'\end{align*}'),
      ]) {
        final source = '$open\nx % $close\nx\n$close x';
        expect(
          _kinds(latexLanguage, source, 'x'),
          ['string', 'string', 'plain'],
          reason: open,
        );
        _skips(latexLanguage, source);
      }
      expect(
        _kinds(latexLanguage, '\\begin{equation}\n\\end{align}\nx', 'x'),
        ['string'],
      );
    });

    test('an unclosed sign ends at a blank line', () {
      for (final open in [r'$', r'$$', r'\[', r'\begin{equation}']) {
        expect(
          _kinds(latexLanguage, '$open x\nx\n \t\nx', 'x').last,
          'plain',
          reason: open,
        );
      }
    });

    test('a percent sign that starts no comment', () {
      expect(_line(latexLanguage, r'50\% off \\% tail'), [
        r'escape:\%',
        r'escape:\\',
        'comment:% tail',
      ]);
      expect(_line(latexLanguage, r'\url{a%20#b} % c'), [
        r'function:\url',
        'punctuation:{',
        'markupLink:a%20#b',
        'punctuation:}',
        'comment:% c',
      ]);
    });

    test('verbatim text with any delimiter', () {
      expect(_line(latexLanguage, r'\verb|%$| \verb*+a|b+ $x$'), [
        r'function:\verb',
        r'markupCode:|%$|',
        r'function:\verb*',
        'markupCode:+a|b+',
        r'string:$x$',
      ]);
      expect(_line(latexLanguage, r'\lstinline[a=b]{x{%}} \mintinline{c}|$|'), [
        r'function:\lstinline',
        'punctuation:[',
        'punctuation:]',
        'markupCode:{x{%}}',
        r'function:\mintinline',
        'punctuation:{',
        'string:c',
        'punctuation:}',
        r'markupCode:|$|',
      ]);
      expect(_line(latexLanguage, r'\verb|open'), [
        r'function:\verb',
        'markupCode:|open',
      ]);
    });

    test('a bracket that never closes is not looked for again', () {
      const units = [
        r'\section[', r'\lstinline[', r'\mintinline[', r'\mintinline{', //
        r'\lstinline{', r'\url{',
      ];
      for (final unit in units) {
        // The last `]` closes every `[`, and no `{` follows it.
        for (final tail in ['', ']']) {
          final line = unit * (60000 ~/ unit.length) + tail;
          for (final skip in [false, true]) {
            final scanner = TokenScanner(line)..skipTokens = skip;
            final clock = Stopwatch()..start();
            for (var i = 0; i < 20; i++) {
              scanner.reset(line);
              skip
                  ? latexLanguage.lexer.skipLine(scanner, StateId.root)
                  : latexLanguage.lexer.lexLine(scanner, StateId.root);
            }
            // Reading on to the end of the line takes seconds here.
            expect(
              clock.elapsedMilliseconds,
              lessThan(1500),
              reason: '$unit$tail skip: $skip',
            );
          }
        }
      }
    });

    test('environments that are not read', () {
      for (final (name, options, kind) in [
        ('verbatim', '', 'markupCode'),
        ('verbatim*', '', 'markupCode'),
        ('lstlisting', '[language={[x]C}]', 'markupCode'),
        ('minted', '[linenos]{python}', 'markupCode'),
        ('comment', '', 'comment'),
      ]) {
        final source =
            '\\begin{$name}$options\n'
            '\$ % \\end{${'x' * name.length}} \\x\n'
            '\\end{$name} \\y';
        expect(_runs(latexLanguage, source)[1], [
          '$kind:\$ % \\end{${'x' * name.length}} \\x',
        ], reason: name);
        expect(_kinds(latexLanguage, source, r'\y'), ['function']);
        _skips(latexLanguage, source);
      }
    });
  });

  group('nginx', () {
    test('directives, values, and variables', () {
      expect(_line(nginxLanguage, 'client_max_body_size 10m; gzip on;'), [
        'keyword:client_max_body_size',
        'number:10m',
        'punctuation:;',
        'keyword:gzip',
        'constant:on',
        'punctuation:;',
      ]);
      expect(_line(nginxLanguage, 't 1h30m 100ms 127.0.0.1:80 10x;'), [
        'keyword:t',
        'number:1h30m',
        'number:100ms',
        'number:127.0.0.1:80',
        'punctuation:;',
      ]);
      expect(_line(nginxLanguage, r'return 301 $scheme://${host}$1 "a $b";'), [
        'keyword:return',
        'number:301',
        r'variable:$scheme',
        r'variable:${host}$1',
        'string:"a ',
        r'variable:$b',
        'string:"',
        'punctuation:;',
      ]);
    });

    test('statements go on over lines', () {
      expect(_runs(nginxLanguage, 'add_header\n  name on\n;x y;'), [
        ['keyword:add_header'],
        ['constant:on'],
        ['punctuation:;', 'keyword:x', 'punctuation:;'],
      ]);
      expect(_runs(nginxLanguage, "f 'a # \$v\nb\\' {' c; # d"), [
        ['keyword:f', "string:'a # ", r'variable:$v'],
        [
          'string:b',
          r"escape:\'",
          "string: {'",
          'punctuation:;',
          'comment:# d',
        ],
      ]);
    });

    test('skipLine reads a line that ends in ; as lexLine does', () {
      _skips(nginxLanguage, 'set_by_lua_block \$a { return 1;\n}\nx;');
      _skips(nginxLanguage, 'location ~\n a;\nif (\$x\n) ;\n\${a};\n x;');
    });

    test('modifiers and patterns of location', () {
      for (final (modifier, kind) in [
        ('=', 'plain'),
        ('^~', 'plain'),
        ('~', 'regex'),
        ('~*', 'regex'),
      ]) {
        final source = 'location $modifier /a\\.php\$ {';
        expect(_kinds(nginxLanguage, source, modifier), ['operator']);
        expect(_kinds(nginxLanguage, source, '/a'), [kind], reason: modifier);
      }
      expect(_line(nginxLanguage, 'location ~ "^/a{3}" { }'), [
        'keyword:location',
        'operator:~',
        'regex:"^/a{3}"',
        'punctuation:{',
        'punctuation:}',
      ]);
      expect(_line(nginxLanguage, r'server_name ~^(a)\.b$;'), [
        'keyword:server_name',
        'operator:~',
        r'regex:^(a)\.b$',
        'punctuation:;',
      ]);
    });

    test('conditions and rewrites', () {
      expect(_line(nginxLanguage, r'if ($a !~* (x|y)) {'), [
        'keyword:if',
        'punctuation:(',
        r'variable:$a',
        'operator:!~*',
        'regex:(x|y)',
        'punctuation:)',
        'punctuation:{',
      ]);
      expect(_line(nginxLanguage, r'if (!-f $f) { rewrite ^(.*)$ /$1; }'), [
        'keyword:if',
        'punctuation:(',
        'operator:!-f',
        r'variable:$f',
        'punctuation:)',
        'punctuation:{',
        'keyword:rewrite',
        r'regex:^(.*)$',
        r'variable:$1',
        'punctuation:;',
        'punctuation:}',
      ]);
    });

    test('Lua blocks end at the brace that closes them', () {
      const source =
          'content_by_lua_block {\n'
          '  local t = { "}" } -- }\n'
          '  s = [[\n'
          '  } ]]\n'
          '} gzip off;';
      final runs = _runs(nginxLanguage, source);
      expect(runs[1], contains('keyword:local'));
      expect(runs[1], contains('comment:-- }'));
      expect(runs[3], ['string:  } ]]']);
      expect(runs[4], [
        'punctuation:}',
        'keyword:gzip',
        'constant:off',
        'punctuation:;',
      ]);
      _skips(nginxLanguage, source);
    });

    test('Lua blocks take the lua of the registry', () {
      final registry = LanguageRegistry.standard.fork()
        ..register(Language(name: 'lua', lexer: Language.plain.lexer));
      final code = nginxLanguage.highlight(
        'set_by_lua_block \$a {\n  return {}\n}\ngzip off;',
        registry: registry,
      );
      expect(code.runsOf(1), isEmpty);
      expect(code.runsOf(3).first.kind, TokenKind.keyword);
    });
  });

  group('batch', () {
    test('words match in any case', () {
      expect(_line(batchLanguage, '@ECHO OfF'), [
        'operator:@',
        'keyword:ECHO',
        'constant:OfF',
      ]);
      expect(_line(batchLanguage, 'If Not Exist a.txt Del a.txt'), [
        'keyword:If',
        'keyword:Not',
        'keyword:Exist',
        'function:Del',
      ]);
    });

    test('rem and :: are comments only as commands', () {
      for (final source in ['rem a', '  REM. a', ':: a', '@rem a']) {
        expect(_line(batchLanguage, source).last, startsWith('comment:'));
      }
      expect(_line(batchLanguage, 'x & rem a').last, 'comment:rem a');
      expect(_line(batchLanguage, '( :: a').last, 'comment::: a');
      expect(_line(batchLanguage, 'echo rem :: a'), [
        'keyword:echo',
        'string:rem :: a',
      ]);
      expect(_line(batchLanguage, 'remove a'), ['function:remove']);
    });

    test('labels', () {
      expect(_line(batchLanguage, ':top'), ['key::top']);
      expect(_line(batchLanguage, 'goto top'), ['keyword:goto', 'key:top']);
      expect(_line(batchLanguage, 'goto :eof'), ['keyword:goto', 'key::eof']);
      expect(_line(batchLanguage, 'call :sub 1'), [
        'keyword:call',
        'key::sub',
        'number:1',
      ]);
      expect(_line(batchLanguage, 'call x.bat'), [
        'keyword:call',
        'function:x.bat',
      ]);
    });

    test('variables', () {
      for (final variable in [
        '%var%',
        '%var:a=b%',
        '%var:~0,3%',
        '%~dp0',
        '%1',
        '%*',
        '%%i',
        '%%~nxi',
        '!var!',
      ]) {
        expect(
          _line(batchLanguage, 'x $variable y'),
          ['function:x', 'variable:$variable'],
          reason: variable,
        );
      }
      expect(_line(batchLanguage, 'echo 100%% ok!'), [
        'keyword:echo',
        'string:100',
        'escape:%%',
        'string:ok!',
      ]);
    });

    test('quotes and percents end with their line', () {
      expect(_runs(batchLanguage, 'echo "a %b\nrem c'), [
        ['keyword:echo', 'string:"a %b'],
        ['comment:rem c'],
      ]);
      expect(_line(batchLanguage, 'x 50% y'), ['function:x', 'number:50']);
      expect(_line(batchLanguage, '"a!" b!'), ['string:"a!"']);
    });

    test('a caret escapes, and at the end goes on', () {
      expect(_line(batchLanguage, 'echo a^&b'), [
        'keyword:echo',
        'string:a',
        'escape:^&',
        'string:b',
      ]);
      expect(_kinds(batchLanguage, 'x ^\n rem\nrem', 'rem'), [
        'plain',
        'comment',
      ]);
      expect(_kinds(batchLanguage, 'echo ^\n rem', 'rem'), ['string']);
      expect(_kinds(batchLanguage, 'x & ^\n rem', 'rem'), ['comment']);
      expect(_kinds(batchLanguage, 'rem ^\n rem', 'rem').last, 'comment');
      expect(_kinds(batchLanguage, 'echo ^^\n rem', 'rem'), ['comment']);
      expect(_kinds(batchLanguage, 'set a=b ^\n rem', 'rem'), ['plain']);
      _skips(batchLanguage, 'x ^\necho a ^\nb ^\n\nrem ^\nset a=^\nx ^^');
    });

    test('if, for, set, and redirections', () {
      expect(_line(batchLanguage, 'if /i "%a%"=="y" goto x'), [
        'keyword:if',
        'attribute:/i',
        'string:"',
        'variable:%a%',
        'string:"',
        'operator:==',
        'string:"y"',
        'keyword:goto',
        'key:x',
      ]);
      expect(
        _line(batchLanguage, 'for /f "tokens=1" %%a in (dir) do echo %%a'),
        [
          'keyword:for',
          'attribute:/f',
          'string:"tokens=1"',
          'variable:%%a',
          'keyword:in',
          'punctuation:(',
          'punctuation:)',
          'keyword:do',
          'keyword:echo',
          'variable:%%a',
        ],
      );
      expect(_line(batchLanguage, 'x >nul 2>&1'), [
        'function:x',
        'operator:>',
        'constant:nul',
        'operator:2>&',
        'number:1',
      ]);
      expect(_line(batchLanguage, 'set /a n+=0x1F'), [
        'keyword:set',
        'attribute:/a',
        'variable:n',
        'operator:+=',
        'number:0x1F',
      ]);
      expect(_line(batchLanguage, 'set "x=a & b"'), [
        'keyword:set',
        'string:"',
        'variable:x',
        'operator:=',
        'string:a & b"',
      ]);
      expect(_line(batchLanguage, 'set "a=1" & echo "2"'), [
        'keyword:set',
        'string:"',
        'variable:a',
        'operator:=',
        'string:1"',
        'operator:&',
        'keyword:echo',
        'string:"2"',
      ]);
      expect(_line(batchLanguage, 'set "50%=1" & "%x"'), isNotEmpty);
      expect(_line(batchLanguage, '(set x=/y) else echo (a)'), [
        'punctuation:(',
        'keyword:set',
        'variable:x',
        'operator:=',
        'punctuation:)',
        'keyword:else',
        'keyword:echo',
        'string:(a)',
      ]);
    });
  });
}
