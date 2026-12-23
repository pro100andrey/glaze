/// Regression tests for the scripting and data lexer audit.
library;

import 'dart:convert';
import 'dart:math';

import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:test/test.dart';

Language _lang(String name) => LanguageRegistry.standard.byName(name)!;

/// Lexes [source] line by line, checking that `skipLine` and the ASCII byte
/// path agree with `lexLine`, and returns `(kind, text)` pairs per line.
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
    expect(lexer.skipLine(skip, state), next, reason: '$name skipLine: $line');
    final tokens = [for (final t in full.tokens()) (t.kind, t.text)];
    if (line.codeUnits.every((c) => c < 128)) {
      final encoded = utf8.encode(line);
      bytes.resetAsciiBytes(encoded, 0, encoded.length, first: i == 0);
      expect(lexer.lexLine(bytes, state), next, reason: '$name bytes: $line');
      expect(
        [for (final t in bytes.packed.toTokens(line)) (t.kind, t.text)],
        tokens,
        reason: '$name bytes: $line',
      );
    }
    out.add(tokens);
    state = next;
  }
  return out;
}

/// Kind of the first token on [line] of [source] whose text contains [text].
TokenKind _kind(String name, String source, int line, String text) => _lex(
  name,
  source,
)[line].firstWhere((t) => t.$2.contains(text), orElse: () => fail(text)).$1;

/// Checks that the last line of [source] is lexed as code again.
void _expectCode(String name, String source, {String word = 'zz'}) {
  final line = _lex(name, '$source\n$word = 1').last;
  expect(
    line.map((t) => t.$1),
    isNot(contains(TokenKind.string)),
    reason: source,
  );
  expect(line.map((t) => t.$1), contains(TokenKind.number), reason: source);
}

void main() {
  group('justfile', () {
    test('many triple strings on one line do not overflow the stack', () {
      for (final quotes in ['""""""', "''''''"]) {
        _lang('just').highlight('x := ${quotes * 10000}');
      }
    });
  });

  group('bash', () {
    test('unclosed (( is carried by skipLine too', () {
      _lex('bash', '((\n x++\n))');
      _lex('bash', 'if (( a ||\n b )); then');
    });

    test('case patterns inside a multi-line substitution', () {
      final lines = _lex(
        'bash',
        'x=\$(case \$y in\n  a) echo 1;;\n  b) echo 2;;\nesac)\necho',
      );
      expect(lines[3], contains((TokenKind.punctuation, ')')));
      expect(lines[2], contains((TokenKind.function, 'echo')));
      expect(lines[4], [(TokenKind.function, 'echo')]);
      expect(
        _kind('bash', r'x=$(case $y in a) echo 1;; esac)', 0, 'echo'),
        TokenKind.function,
      );
      final list = _lex(
        'bash',
        'x=\$(case \$y in\n  a) for f in if done; do echo 1; done;;\nesac)\nls',
      );
      expect(list[1], isNot(contains((TokenKind.keyword, 'if'))));
      expect(list[1], contains((TokenKind.function, 'echo')));
      expect(list[3], [(TokenKind.function, 'ls')]);
    });

    test('every form of a case pattern keeps the substitution open', () {
      const patterns = [
        '(a)', '"a")', "'a b' | c)", r'$z)', r'$(ls))', '`ls`)', r'\))', //
        '@(a|b))', '(@(a|b)|c)', '( a | b )', '*)', 'esac-x)', r'"$a"*)',
      ];
      for (final pattern in patterns) {
        for (final gap in [' ', '\n']) {
          final lines = _lex(
            'bash',
            'x=\$(case \$y in$gap$pattern pwd;; b) pwd;;${gap}esac)\necho a',
          );
          final code = lines.expand((line) => line).toList();
          expect(
            code.where((t) => t == (TokenKind.function, 'pwd')),
            hasLength(2),
            reason: '$pattern, $code',
          );
          expect(code, contains((TokenKind.keyword, 'esac')), reason: pattern);
          expect(lines.last.first, (TokenKind.function, 'echo'));
        }
      }
      // `in` on a line of its own, and code that is not finished yet.
      final split = _lex('bash', 'x=\$(case \$y\nin (a) pwd;; esac)\npwd');
      expect(split[1].first, (TokenKind.keyword, 'in'));
      expect(split[1], contains((TokenKind.function, 'pwd')));
      expect(split[2], [(TokenKind.function, 'pwd')]);
      final open = _lex('bash', 'x=\$(case \$y in\nfoo; pwd)\npwd');
      expect(open[2], [(TokenKind.function, 'pwd')]);
    });

    test('a command follows a quoted pattern but not an extended glob', () {
      expect(_kind('bash', '"start") pwd;;', 0, 'pwd'), TokenKind.function);
      expect(_kind('bash', '("a") pwd;;', 0, 'pwd'), TokenKind.function);
      expect(_kind('bash', '(ls | cat)', 0, 'cat'), TokenKind.function);
      expect(
        _kind('bash', 'ls *(a|b) pwd', 0, 'pwd'),
        isNot(TokenKind.function),
      );
      expect(
        _kind('bash', r'[[ $a =~ ^(a|b)c$ ]]', 0, 'c'),
        isNot(TokenKind.function),
      );
    });

    test('continuation and array lines are not commands', () {
      final run = _lex('bash', 'docker run \\\n  --rm \\\n  img\nls');
      expect(run[1].any((t) => t.$1 == TokenKind.function), isFalse);
      expect(run[2].any((t) => t.$1 == TokenKind.function), isFalse);
      expect(run[3], [(TokenKind.function, 'ls')]);
      expect(_kind('bash', 'a && \\\n  make', 1, 'make'), TokenKind.function);
      final array = _lex('bash', 'arr=(\n  foo\n  "b" \$(cmd)\n)\nls');
      expect(array[1].any((t) => t.$1 == TokenKind.function), isFalse);
      expect(array[2], contains((TokenKind.function, 'cmd')));
      expect(array[4], [(TokenKind.function, 'ls')]);
    });

    test(r'deprecated $[...] does not open a heredoc', () {
      expect(_lex('bash', 'echo \$[1<<2]\nls')[1], [
        (TokenKind.function, 'ls'),
      ]);
    });
  });

  group('quadratic', () {
    test('a look-ahead that fails is not repeated', () {
      // Each took seconds to minutes in a line of this length.
      const units = [
        ('bash', r'[${'), ('bash', r'"${'), ('bash', r'$((a b '), //
        ('perl', '/['), ('perl', r'\/'), ('perl', '}<<E '),
        ('javascript', r"'\("), ('javascript', r'\/'),
        ('svelte', '{/[}'), ('css', r'{\"~'), ('scss', r"$a\'${a:a"),
        ('html', ' a="1"'), ('ruby', '{{%'), ('ruby', '%(('),
      ];
      for (final (name, unit) in units) {
        final head = name == 'html' ? '<a' : '';
        final line = head + unit * (60000 ~/ unit.length);
        for (final skip in [false, true]) {
          final states = StateTable();
          final scanner = TokenScanner(line, states)..skipTokens = skip;
          final lexer = _lang(name).lexer;
          final clock = Stopwatch()..start();
          skip
              ? lexer.skipLine(scanner, StateId.root)
              : lexer.lexLine(scanner, StateId.root);
          expect(
            clock.elapsedMilliseconds,
            lessThan(1500),
            reason: '$name $unit skip: $skip',
          );
        }
      }
    });

    test('a long run of [ is linear', () {
      for (final name in ['log', 'powershell', 'gitignore']) {
        final line = '[' * 65000;
        final clock = Stopwatch()..start();
        _lang(name).highlight(line);
        // Quadratic scanning takes seconds here.
        expect(clock.elapsedMilliseconds, lessThan(1500), reason: name);
      }
    });

    test('repeated case patterns and SQL strings are linear', () {
      for (final (name, unit) in [('bash', '(*)'), ('sql', "?'")]) {
        final line = unit * (65000 ~/ unit.length);
        final clock = Stopwatch()..start();
        for (var i = 0; i < 4; i++) {
          _lang(name).highlight(line);
        }
        expect(clock.elapsedMilliseconds, lessThan(1500), reason: name);
      }
    });
  });

  group('perl', () {
    test('quote operators do not leak a quote', () {
      for (final source in [
        r'$x =~ s/"//g;',
        r"s/'/\\'/g;",
        r'$s =~ tr/"//d;',
        'y/"/x/;',
        r'$x =~ m{"};',
        's{"}{x}g;',
        "s{'}\n {x}ge;",
        's#"##g;',
        's;";;g;',
        'my \$q = qq{\n  it\'s {nested} "\n};',
        "my \$w = qw(\n  don't\n);",
        'my \$r = qr[\n "\n]i;',
        "f(q!it's!, q|\"|, m<'>);",
      ]) {
        _expectCode('perl', source, word: r'my $zz');
      }
      expect(_kind('perl', r'$x =~ s/"//g;', 0, '"'), TokenKind.regex);
      expect(_kind('perl', 'qw(\n a b\n)', 1, 'a b'), TokenKind.string);
    });

    test('a computed name does not leak its quotes', () {
      for (final source in const [
        r'my $ok = \@{"${pkg}::EXPORT_OK"};',
        r'@{"${pkg}::MoY"}{@{"${pkg}::MoY"}} = (0 .. 9);',
        r'$v = ${ "$args->{module}"."::VERSION" };',
        r"return \%{'main::'};",
        r'push @{$x->{"a}"}}, 1;',
        r'my $n = $#{$x->{"a"}};',
        '*LIST_SEPARATOR = *"	;',
        "*X = *'	;",
      ]) {
        _expectCode('perl', source, word: r'my $zz');
      }
      for (final name in const [r'${name}', '@{ name }', r'${^MATCH}']) {
        expect(
          _lex('perl', 'f($name);').single,
          contains((TokenKind.variable, name)),
        );
      }
    });

    test('a regular expression may span lines', () {
      final match = _lex(
        'perl',
        r'$x =~ /^'
            '\n  (\\d+) # it\'s\n  "\n/x;\nmy \$y = 1;',
      );
      expect(match[1].last.$1, TokenKind.regex);
      expect(match[4].first, (TokenKind.keyword, 'my'));
      final start = _lex('perl', 'my (\$a) =\n  /^(a)\n  "b"/x;\nmy \$y;');
      expect(start[2].first.$1, TokenKind.regex);
      expect(start[3].first, (TokenKind.keyword, 'my'));
      for (final source in const [
        r'my $a = $b / 2;',
        r'my $a = shift / 2;',
        'my \$a = \$b\n  / 2;',
        'my \$a = f(1)\n  /2;',
        'my \$a = \$b\n  /\$c;',
        'my \$a = \$b\n  /(\$c + 1);',
        r'my $a = f($b) / $c;',
        r'$a /= 2;',
      ]) {
        _expectCode('perl', source, word: r'my $zz');
      }
    });

    test('code ends at __END__ and __DATA__', () {
      for (final mark in const ['__END__', '__DATA__']) {
        final lines = _lex(
          'perl',
          "f();\n\$mark\nit's data\n=head1 NAME\nx\n=cut\nif q{\n".replaceAll(
            r'$mark',
            mark,
          ),
        );
        expect(lines[1].single.$1, TokenKind.comment);
        expect(lines[2].single.$1, TokenKind.plain);
        expect(lines[4].single.$1, TokenKind.docComment);
        expect(lines[6].single, (TokenKind.plain, 'if q{'));
      }
    });

    test('a leading :: names the main package', () {
      final line = _lex('perl', r'my @a = ($::x, @::y, $;, 1);').single;
      expect(line, contains((TokenKind.variable, r'$::x')));
      expect(line, contains((TokenKind.variable, '@::y')));
      expect(line, contains((TokenKind.variable, r'$;')));
      final prototype = _lex('perl', r'sub f($;$) { }').single;
      expect(prototype, isNot(contains((TokenKind.variable, r'$;'))));
    });

    test('words that only look like quote operators stay words', () {
      for (final source in [
        "my %h = (y => 1, s => 'a');",
        r'$h{s} = $h{y} + $o->y + $o->s;',
        'sub y { return 1 }',
        r'if (-s $file) { }',
        'my @v = @h{q,w};',
        'Foo::m(1);',
        'if (1) { y; }',
        'y: for (@a) { last y; }',
        'f(s, q);',
      ]) {
        _expectCode('perl', source, word: r'my $zz');
        expect(
          _lex('perl', source).first.any((t) => t.$1 == TokenKind.regex),
          isFalse,
          reason: source,
        );
      }
    });

    test('punctuation variables', () {
      for (final source in [
        r'local $" = ",";',
        r"my $p = $';",
        r'local $/;',
        r'my $n = $#{$a} + $#b + $$c;',
      ]) {
        _expectCode('perl', source, word: r'my $zz');
      }
      expect(_kind('perl', r'local $" = 1;', 0, r'$"'), TokenKind.variable);
    });

    test('names like quote operators are read as perl reads them', () {
      // What `perl -MO=Deparse` makes of each.
      const code = [
        r'*s=\&foo;', r'local *y=\&bar;', r'&s($x);', r'$x->s($y);', //
        'my %h=(s=>1);', r'$h{s};', r'$h{ y };', r'-s($f);', r'sub y($) {1}',
        r'main::s($x);', r'$x{y}{m};', '@s=(1);', '%y=(1,2);', r'$#s=1;',
        r'$#{s};', '@{y}=(1);', r'%$s=(1);', r'\*s;', r'\&y;', 'y => 1;',
        '(s=>1,y=>2);', r'$s=1;', r'${s}=1;', r'${ s }=1;', '*{s}=1;',
        '&{s}(1);', r'&$s(1);', 'print STDOUT s=>1;', 'defined &y;',
        'exists &s;', '*y{CODE};', '*s;', 'package y;', 'package s::Foo;',
        'require y::Foo;', 'use s::Foo;', 'CORE::s(1);', 'CORE::y(a)(b);',
      ];
      for (final source in code) {
        _expectCode('perl', source, word: r'my $zz');
      }
      const quotes = [r'$x and y();', r'$x = 2*y();', r'$x = 2**y();'];
      for (final source in quotes) {
        expect(_kind('perl', '$source\n1', 1, '1'), TokenKind.string);
      }
    });

    test('a power or a handle is not the glob of a punctuation variable', () {
      for (final (source, name) in [
        (r'my $p = 2**$n;', r'$n'),
        (r'my $p = $x**$y;', r'$y'),
        (r'*$self->{fh};', r'$self'),
        (r'local *$name;', r'$name'),
        (r'*$_{CODE};', r'$_'),
      ]) {
        final line = _lex('perl', source).single;
        expect(line, contains((TokenKind.variable, name)), reason: source);
      }
      expect(_kind('perl', '*" = 1;', 0, '*"'), TokenKind.variable);
    });

    test('a file handle in braces may have braces', () {
      _expectCode('perl', "print {\$x->{fh}}<<EOF;\ndon't\nEOF");
    });

    test('a sub named like a quote operator is called with &', () {
      _expectCode('perl', r'my @r = &s($x);', word: r'my $zz');
      _expectCode('perl', 'my @r = &y;', word: r'my $zz');
      expect(_kind('perl', r'$a &&s/x/y/', 0, 's/x/y/'), TokenKind.regex);
    });

    test('heredocs', () {
      _expectCode('perl', r'my $x = 1<<4;', word: r'my $zz');
      _expectCode('perl', 'print << "EOF";\nit\'s\nEOF', word: r'my $zz');
      _expectCode('perl', "print <<~END;\n  it's\n  END", word: r'my $zz');
      _expectCode('perl', 'f(<<A, <<B);\n\'\nA\n"\nB', word: r'my $zz');
      _expectCode('perl', "print \$fh <<EOF;\n'\nEOF", word: r'my $zz');
      final lines = _lex('perl', 'print <<EOF . f(1);\nhi\nEOF');
      expect(lines[0], contains((TokenKind.function, 'f')));
      expect(lines[1], [(TokenKind.string, 'hi')]);
      for (final source in const [
        "print <<eof;\ndon't\neof",
        'croak << "HERE";\ndon\'t\nHERE',
        "croak <<eof;\ndon't\neof",
        "if (1) {croak <<eof}\ndon't\neof",
        "print FH<<EOF;\ndon't\nEOF",
        'print {\$fh}<<"a b";\ndon\'t\na b',
        "printf \$fh<<EOF, 1;\ndon't\nEOF",
        r'my $x = FOO<<BAR;',
        r'my $x = $y{a}<<BAR;',
        r'my $x = $y <<shift;',
        r'my $x = FLAG <<shift;',
        r'my $x = ${y} << "2";',
        r'my $x = $self->bits << "2";',
      ]) {
        _expectCode('perl', source, word: r'my $zz');
      }
    });
  });

  group('bash expansions', () {
    test('a shift in the head of a loop is not a heredoc', () {
      const head = 'for ((i = 1; i < (1 << n); i++))';
      for (final source in ['$head; do', '$head do', '$head\ndo', '$head {']) {
        _expectCode('bash', '$source\necho 1');
        final first = _lex('bash', source).first;
        expect(first, contains((TokenKind.variable, 'i')), reason: source);
      }
      expect(_kind('bash', '$head do', 0, 'do'), TokenKind.keyword);
    });

    test('a closing paren in a value does not make a case pattern', () {
      for (final source in const [
        r'x="${a//\)/]}"',
        r'x=${a//\)/]}',
        'x=")"',
        "x=')'",
        r'"${a//\)/]}" b',
        r'echo\) "a"',
      ]) {
        _expectCode('bash', '$source\ntrue');
      }
      final lines = _lex('bash', 'case x in\n"b c")  ls;;\n\\)|d) ls;;\nesac');
      expect(lines[1], contains((TokenKind.function, 'ls')));
      expect(lines[2], contains((TokenKind.function, 'ls')));
      expect(lines[3], [(TokenKind.keyword, 'esac')]);
    });

    test('an apostrophe in a quoted default is text', () {
      for (final source in const [
        r'''echo "${x:-it's}"''',
        r'''echo "${x%'}'}"''',
        r'''echo "${x//'"'/}"''',
        r'''echo ${x:-'}'}''',
        "cat <<E\n\${x:-it's}\nE",
      ]) {
        _expectCode('bash', source);
        final last = _lex('bash', source).last.last.$2;
        expect(last, anyOf('"', endsWith('}'), 'E'), reason: source);
      }
    });

    test('an expansion may span lines', () {
      for (final source in const [
        'A=\${1:?"T \$(\n  echo\n)"}',
        'B="\${x:-\n it\'s\n \$(ls "a")\n}"',
        'a=\$(echo \${x:-\$(\n ls) } )',
        'z=\${(f)"\$(\n ls\n)"}',
        'a=\${x:-\\}\n}',
      ]) {
        _expectCode('bash', source);
      }
      final lines = _lex('bash', 'A=\${1:?"T \$(\n  echo\n)"}');
      expect(lines[1].last, (TokenKind.function, 'echo'));
      expect(lines[2].last, (TokenKind.variable, '}'));
    });

    test('an unfinished expansion ends with its line', () {
      _expectCode('bash', r'echo ${x');
      _expectCode('bash', 'cat <<E\n\${x:-\nE');
      _expectCode('bash', r'x="${x:-{}"');
      _expectCode('bash', r'x="${x:-{}}"');
      _expectCode('bash', r'x="${b:-${c:-{}}"');
    });

    test('nested subshells are not arithmetic', () {
      for (final source in const [
        r'X=$((python3 a.py --do="b" && echo "it") || echo "no")',
        '((gzip -c "\$f" 4>&-\n echo "it\'s") 3>&-) 5<&0',
        '((cd a; ls) | wc)',
        r'if ((a > (1+2))); then x=$(((1+2)*3)); fi',
        'x=\$(( a +\n b ))',
        r'x=$((${#a}*2))',
      ]) {
        _expectCode('bash', source);
      }
      expect(
        _lex('bash', r'X=$((ls -l) | wc)').single,
        contains((TokenKind.function, 'ls')),
      );
      expect(
        _lex('bash', r'X=$((ls - l))').single,
        contains((TokenKind.variable, 'ls')),
      );
    });
  });

  test('log: an apostrophe inside a word is not a string', () {
    final line = _lex('log', "ERROR Couldn't connect, code=500")[0];
    expect(line, contains((TokenKind.key, 'code')));
    expect(_kind('log', "msg='a b'", 0, 'a b'), TokenKind.string);
  });

  for (final (name, open) in const [
    ('perl', 'print <<EOF;'),
    ('ruby', 'puts <<EOF'),
  ]) {
    test('$name: a heredoc opened inside a Bash heredoc has a body', () {
      final source =
          "cat <<'${name.toUpperCase()}'\n$open\n"
          "it's 1 text\nEOF\n"
          '${name.toUpperCase()}\nzz=1';
      final lines = _lex('bash', source);
      expect(lines[2], [(TokenKind.string, "it's 1 text")]);
      expect(lines[3], [(TokenKind.string, 'EOF')]);
      expect(lines.last.first.$2, startsWith('zz'));
    });
  }

  test('ruby: a heredoc opened in open interpolation has one body', () {
    final lines = _lex('ruby', 'a = "#{f(<<A,\ntext 1\nA\n  2)}"\nzz = 1');
    expect(lines[1], [(TokenKind.string, 'text 1')]);
    expect(lines[3].map((t) => t.$1), contains(TokenKind.number));
    expect(lines.last.map((t) => t.$1), contains(TokenKind.number));
  });

  test('ocaml: @@ before a string and escaped quotes in comments', () {
    _expectCode('ocaml', r'let _ = failwith @@"say \"hi\""');
    _expectCode('fsharp', r'let p = @"c:\"');
    _expectCode('ocaml', r'''(* '\"' *) let s = "x"''');
    _expectCode('ocaml', r'''(* '"' '\'' *) let s = "x"''');
  });

  test('dockerfile: a test with one quoted operand is shell', () {
    List<(TokenKind, String)> run(String rest) =>
        _lex('dockerfile', 'RUN [ $rest').single;
    expect(
      run(r'"$DEBUG" ] && echo on'),
      contains((TokenKind.operator, '&&')),
    );
    expect(run('"ls" ]').last.$1, TokenKind.punctuation);
    expect(run('"ls", "-l" ]').last.$1, TokenKind.punctuation);
  });

  test('ruby: a heredoc opened in closed interpolation has a body', () {
    for (final open in const [
      'q = "SELECT #{<<~COLS} FROM t"',
      'q = "#{a} #{f(<<~COLS)} #{b}"',
      'q = "#{"#{<<~COLS}"}"',
    ]) {
      final lines = _lex('ruby', "$open\n  it's 1\nCOLS\nzz = 1");
      expect(lines[1], [(TokenKind.string, "  it's 1")], reason: open);
      expect(lines[2], [(TokenKind.string, 'COLS')], reason: open);
      expect(
        lines[3].map((t) => t.$1),
        contains(TokenKind.number),
        reason: open,
      );
    }
  });

  test('markdown: a guest starts where its fence does', () {
    for (final (first, rest) in const [
      ('> ', '> '),
      ('>', '>'),
      ('> > ', '> > '),
      ('   ', '   '),
      ('- ', '  '),
      ('1. ', '   '),
      ('> - ', '>   '),
      ('- > ', '  > '),
      ('\t', '\t'),
    ]) {
      final list = first.trim().isEmpty ? '1. step\n' : '';
      final lines = _lex(
        'markdown',
        '$list$first```bash\n${rest}cat <<EOF\n${rest}hi 1\n${rest}EOF\n'
            '${rest}echo 2\n$rest```\ntext',
      ).skip(list.isEmpty ? 0 : 1).toList();
      final reason = '"$first"';
      expect(lines[2].last, (TokenKind.string, 'hi 1'), reason: reason);
      expect(lines[3].last, (TokenKind.string, 'EOF'), reason: reason);
      expect(lines[4].last, (TokenKind.number, '2'), reason: reason);
      expect(lines[5].last.$1, TokenKind.markupCode, reason: reason);
      expect(lines[6].single, (TokenKind.plain, 'text'), reason: reason);
    }
  });

  test('fuzz: a fenced guest reads like the same code on its own', () {
    const fragments = [
      'a', '=', '"', "'", '`x', '<<EOF', 'EOF', '#', '//', '/*', '*/', '(', //
      ')', '{', '}', '<b>', ' ', '  ', '1', r'$x', r'${', 'é', '\u{1F680}',
      '"""',
      'end',
      'if',
      'def',
      '--',
      '=begin',
      '=end',
      r'\',
      '|',
      ':',
      '-',
      '@',
    ];
    // These read a line differently from its start or by what is around it.
    const skipped = {'markdown', 'php', 'http'};
    final guests = [
      for (final language in LanguageRegistry.standard.all)
        if (language != Language.plain && !skipped.contains(language.name))
          language,
    ];
    List<TokenKind> kinds(Highlighted h, int line) => [
      for (final token in h.lineTokens(line).toTokens(h.lineText(line)))
        ...List.filled(token.text.length, token.kind),
    ];
    final rng = Random(11);
    for (var n = 0; n < 6000; n++) {
      final guest = guests[rng.nextInt(guests.length)];
      final prefix = const ['> ', '   ', '> > ', '>   '][rng.nextInt(4)];
      final lines = [
        for (var i = rng.nextInt(5); i >= 0; i--)
          'x${[
                for (var k = rng.nextInt(7); k >= 0; k--) //
                fragments[rng.nextInt(fragments.length)],
              ].join()}'
              .substring(rng.nextInt(2)),
      ];
      for (var i = rng.nextInt(3); i > 0; i--) {
        lines.insert(rng.nextInt(lines.length + 1), '');
      }
      // The first line of a source has rules of its own.
      final alone = guest.highlight(['', ...lines].join('\n'));
      final fenced = _lang('markdown').highlight(
        [
          '',
          '$prefix```${guest.name}',
          for (final line in lines)
            if (line.isEmpty) prefix.trimRight() else '$prefix$line',
        ].join('\n'),
      );
      for (var i = 0; i < lines.length; i++) {
        expect(
          kinds(fenced, i + 2).skip(prefix.length),
          kinds(alone, i + 1),
          reason: '${guest.name} "$prefix" $lines line $i',
        );
      }
    }
  });

  test('markdown: a list goes on after lazy text and inside quotes', () {
    for (final source in const [
      '- item\nwrapped\n\n    ```\n    a *b*\n    ```',
      '- item\n`code` too\n\n    ```\n    a *b*\n    ```',
      '> - item\n>\n>     ```\n>     a *b*\n>     ```',
      '> - item\n> wrapped\nlazy\n>\n>     ```\n>     a *b*\n>     ```',
      '- item\n  > quote\n\n    ```\n    a *b*\n    ```',
      '1. item\n   - inner\n\n     ```\n     a *b*\n     ```',
    ]) {
      final lines = _lex('markdown', source);
      for (final line in lines.skip(lines.length - 3)) {
        expect(line.last.$1, TokenKind.markupCode, reason: source);
      }
    }
    for (final source in const [
      '- item\n\ntext\n\n    ```\n    a *b*',
      '- item\n# Title\n\n    ```\n    a *b*',
      '- item\n\n***\n\n    ```\n    a *b*',
      '> - item\n\n    ```\n    a *b*',
      '> - item\n>\n> text\n>\n>     ```\n>     a *b*',
      '- item\n> quote\n\n    ```\n    a *b*',
      '- item\n\n> quote\n>\n>     ```\n>     a *b*',
    ]) {
      expect(
        _lex('markdown', source).last.map((t) => t.$1),
        isNot(contains(TokenKind.markupCode)),
        reason: source,
      );
    }
  });

  test('markdown: a guest sees the blank lines of its fence', () {
    for (final prefix in const ['', '> ', '  ']) {
      final blank = prefix.trimRight();
      final c = _lex(
        'markdown',
        '$prefix```c\n$prefix// x \\\n$blank\n${prefix}int y;',
      );
      expect(c.last, contains((TokenKind.type, 'int')), reason: prefix);
      final bash = _lex(
        'markdown',
        '$prefix```bash\n${prefix}echo a \\\n$blank\n${prefix}echo b',
      );
      expect(bash.last, contains((TokenKind.function, 'echo')));
    }
  });

  test('markdown: tokens behind a prefix are joined and in order', () {
    final lines = _lex(
      'markdown',
      '1. a\n\n   ```js\n     b = 1;\n   c\n   ```',
    );
    expect(lines[3].first, (TokenKind.plain, '     b '));
    expect(lines[4].single, (TokenKind.plain, '   c'));
    expect(lines[3].map((t) => t.$2).join(), '     b = 1;');
  });

  test('markdown: braced fence names select the language', () {
    for (final info in const [
      '{r}',
      '{r setup, echo=FALSE}',
      ' {r, echo=FALSE}',
      '{.r .numberLines}',
      '{ .r }',
    ]) {
      final lines = _lex('markdown', '```$info\nx <- 1 # one\n```\ntext');
      expect(lines[1].last, (TokenKind.comment, '# one'), reason: info);
      expect(lines[2].single.$1, TokenKind.markupCode, reason: info);
    }
    final plain = _lex('markdown', '```{}\nx <- 1 # one\n```');
    expect(plain[1].single.$1, TokenKind.markupCode);
  });

  test('r: R Markdown is not lexed as R', () {
    expect(_lang('r').extensions, isNot(contains('rmd')));
  });

  group('ocaml', () {
    test('(*) is an operator of F# and opens a comment in OCaml', () {
      final lines = _lex('fsharp', 'List.fold (*) 1 xs\nlet y = 1');
      expect(lines[0], contains((TokenKind.operator, '(*)')));
      expect(lines[1], contains((TokenKind.keyword, 'let')));
      expect(_lex('ocaml', '(*) let x = 1 (**)').single, [
        (TokenKind.comment, '(*) let x = 1 (**)'),
      ]);
      _expectCode('fsharp', '(* (*) *)', word: 'let zz');
      _expectCode('ocaml', '(* (*) *) *)', word: 'let zz');
    });

    test('// is an operator of OCaml only', () {
      _expectCode('ocaml', 'let p = dir // "a"', word: 'let zz');
      expect(_kind('ocaml', 'dir // file', 0, '//'), TokenKind.operator);
      for (final name in ['fsharp', 'reason']) {
        expect(_kind(name, 'x // y', 0, '// y'), TokenKind.comment);
        expect(_kind(name, '/// y', 0, '/// y'), TokenKind.docComment);
      }
    });

    test('Reason block comments nest', () {
      final lines = _lex('reason', '/* a /* b */\nc */ switch (x) {');
      expect(lines[1].first, (TokenKind.comment, 'c */'));
      expect(lines[1], contains((TokenKind.keyword, 'switch')));
      expect(_kind('reason', '/** a */', 0, '/** a */'), TokenKind.docComment);
      expect(_kind('reason', '/**/ let', 0, '/**/'), TokenKind.comment);
    });

    test('F# records are no raw strings, OCaml variants no attributes', () {
      final record = _lex('fsharp', '{| Name = 1 |}\nlet y = 1');
      expect(record[0].map((t) => t.$1), isNot(contains(TokenKind.string)));
      expect(_kind('ocaml', '{|a|}', 0, '{|a|}'), TokenKind.string);
      expect(
        _lex('ocaml', '[< `A | `B ]').single.map((t) => t.$1),
        isNot(contains(TokenKind.annotation)),
      );
      expect(_kind('fsharp', '[<Literal>]', 0, '[<L'), TokenKind.annotation);
      expect(_kind('ocaml', '[@inline]', 0, '[@i'), TokenKind.annotation);
    });

    test('keywords of the other dialects are names', () {
      for (final word in ['default', 'return', 'select', 'use', 'switch']) {
        expect(_kind('ocaml', 'f $word', 0, word), TokenKind.plain);
      }
      expect(_kind('fsharp', 'yield x', 0, 'yield'), TokenKind.keyword);
      expect(_kind('fsharp', 'functor x', 0, 'functor'), TokenKind.plain);
    });

    test('F# verbatim and triple-quoted strings', () {
      _expectCode('fsharp', r'let p = @"C:\dir\"', word: 'let zz');
      _expectCode('fsharp', 'let p = @"a ""b""\n c"', word: 'let zz');
      _expectCode('fsharp', 'let p = """say "hi\nnow"""', word: 'let zz');
      expect(
        _kind('fsharp', 'let p = """say "hi" now"""', 0, 'hi'),
        TokenKind.string,
      );
    });

    test('a string inside a comment hides its closer', () {
      _expectCode('ocaml', '(* "*)" *)', word: 'let zz');
      _expectCode('ocaml', "(* '\"' and a lone \" *)", word: 'let zz');
      expect(_kind('ocaml', '(* "*)" *)', 0, '" *)'), TokenKind.comment);
    });
  });

  group('sql', () {
    test('MySQL backslash quote and # comments do not leak', () {
      for (final source in [
        r"VALUES ('it\'s', 'b');",
        "# it's a comment",
        "SELECT 'a' # it's",
        "id INT, # it's the key",
      ]) {
        expect(
          _lex('sql', '$source\nSELECT 1;')[1].first,
          (TokenKind.keyword, 'SELECT'),
          reason: source,
        );
      }
    });

    test('a temporary table may follow its keyword on the next line', () {
      for (final head in const ['SELECT * FROM', 'a  left Join ', 'INTO']) {
        final lines = _lex('sql', '$head\n    #orders o\n#note one\nSELECT 1');
        final kinds = [for (final line in lines) line.map((t) => t.$1)];
        expect(kinds[1], isNot(contains(TokenKind.comment)), reason: head);
        expect(kinds[2].single, TokenKind.comment, reason: head);
      }
      for (final gap in const [
        '',
        '  ',
        '-- all of them',
        '/* all */',
        '#all of them',
      ]) {
        for (final head in const ['FROM', 'JOIN /* x */ -- y', 'INTO #']) {
          final lines = _lex('sql', '$head\n$gap\n#orders o\n#note one');
          final kinds = [for (final line in lines) line.map((t) => t.$1)];
          final reason = '$head/$gap';
          final named = gap.startsWith('#') ? 1 : 2;
          expect(
            kinds[named],
            isNot(contains(TokenKind.comment)),
            reason: reason,
          );
          expect(kinds[3].single, TokenKind.comment, reason: reason);
        }
      }
      for (final head in const ['-- taken from', 'SELECT', "'\n' my_from"]) {
        final line = _lex('sql', '$head\n#orders o').last;
        expect(line.single.$1, TokenKind.comment, reason: head);
      }
    });

    test('SQL Server temporary tables and PostgreSQL xor are not comments', () {
      for (final source in const [
        'SELECT #t.id FROM #t',
        'SELECT a FROM b JOIN #a ON #a.id = #b.id',
        'SELECT a FROM b, #c',
        'SELECT a FROM #b, #c WHERE a = 1',
        'SELECT * FROM #a a, #b b WHERE a.id = b.id',
        'SELECT * FROM x AS y, #b AS b JOIN c ON b.id = c.id',
        'CREATE PROCEDURE #p AS SELECT 1',
        'create proc #p @a int as select 1',
        'SET IDENTITY_INSERT #t ON',
        'CREATE INDEX ix ON #t(id)',
        'INSERT #t VALUES (1)',
        'DELETE #t WHERE a = 1',
        'SELECT ##g.* FROM ##g',
        'SELECT a # b FROM t',
        'SELECT 17 # 5 AS x',
        'SELECT a FROM t WHERE flags # 4 = 0 AND b = 1',
        'SELECT a # b + 1',
        'SELECT a # b::int',
        'SELECT * FROM a,#b x WHERE a.id = x.id',
        'SELECT (a)#b FROM t',
      ]) {
        expect(
          _lex('sql', source).single.map((t) => t.$1),
          isNot(contains(TokenKind.comment)),
          reason: source,
        );
      }
      for (final source in const [
        '#drop table t',
        'SELECT 1 # total from last year',
        'id INT, #the key',
        'SELECT a FROM t ORDER BY a, #then the rest',
        'id INT, # the key',
        'SELECT #first column',
        "SELECT 1;# it's a comment",
        'id INT,# the key',
        "SELECT f(x)# it's a comment",
        "SELECT 'a'# it's a comment",
        'SELECT EXTRACT(YEAR FROM d), #the year it was',
        'SELECT * FROM a; SELECT x, #the first one',
      ]) {
        final last = _lex('sql', source).single.last;
        expect(last.$1, TokenKind.comment, reason: source);
      }
      // The list of `FROM` goes on after a trailing comma, others do not.
      for (final source in const [
        'SELECT * FROM a,\n  #b x',
        'SELECT * FROM\n  a, -- one\n  b,\n\n  #c x',
        'SELECT * FROM a\n  , #b x',
      ]) {
        final last = _lex('sql', source).last;
        expect(last.map((t) => t.$1), isNot(contains(TokenKind.comment)));
      }
      for (final source in const [
        'SELECT * FROM /* pick\n one */ #temp',
        'SELECT * FROM /* /* pick\n */ one\n */ #temp',
        'SELECT * FROM a /* pick\n one */, #temp',
      ]) {
        final last = _lex('sql', source).last.last;
        expect(last.$1, isNot(TokenKind.comment), reason: source);
      }
      for (final source in const [
        'SELECT\n  x,\n  #the first one',
        'INSERT INTO\n  t (a,\n  #the first one',
      ]) {
        final last = _lex('sql', source).last.last;
        expect(last.$1, TokenKind.comment, reason: source);
      }
    });

    test('fuzz: skipped lines end where lexed ones do around tables', () {
      const parts = [
        'FROM', 'from', 'JOIN', 'xFROM', '_from', '1', '~', ',', ' ', ';', //
        '0x', 'b', 'join', '.5', 'e', r'$',
        '(', ')', '#', '#t', '-- x', '/*', '*/', "'", 'a', '.', 'as', 'é',
      ];
      final rng = Random(5);
      for (var n = 0; n < 20000; n++) {
        final lines = [
          for (var i = rng.nextInt(3); i >= 0; i--)
            [
              for (var k = rng.nextInt(6); k >= 0; k--)
                parts[rng.nextInt(parts.length)],
            ].join(),
        ];
        final states = StateTable();
        final lexed = TokenScanner('', states);
        final skipped = TokenScanner('', states)..skipTokens = true;
        final lexer = _lang('sql').lexer;
        var a = StateId.root;
        var b = StateId.root;
        for (final line in lines) {
          lexed.reset(line);
          skipped.reset(line);
          a = lexer.lexLine(lexed, a);
          b = lexer.skipLine(skipped, b);
          expect(b, a, reason: '$lines');
        }
      }
    });

    test('standard and PostgreSQL forms are unchanged', () {
      expect(_kind('sql', r"SELECT 'C:\', 'x';", 0, 'x'), TokenKind.string);
      for (final source in [
        "SELECT d #>> '{a}';",
        "SELECT d #- '{a}';",
        "SELECT 5 # 3, 'x';",
        "SELECT a # b, 'x';",
        "SELECT * INTO #tmp FROM t WHERE a = 'x';",
      ]) {
        expect(
          _lex('sql', source)[0].any((t) => t.$1 == TokenKind.comment),
          isFalse,
          reason: source,
        );
      }
    });
  });

  test('cmake: an unclosed reference ends with its quoted argument', () {
    for (final source in const [
      r'if(a MATCHES "\\$<CONFIG")',
      r'string(PREPEND x "$<HOST_LINK:SHELL:")',
      r'string(JOIN "" x "$<$<BOOL:" y ">:z>")',
      r'set(x "${")',
    ]) {
      final lines = _lex('cmake', '$source\nset(y 1)');
      expect(lines.last.first, (TokenKind.keyword, 'set'), reason: source);
    }
    expect(
      _lex('cmake', r'set(x "a $<IF:$<BOOL:1>,b,c> d")').single,
      contains((TokenKind.variable, r'$<IF:$<BOOL:1>,b,c>')),
    );
  });

  test('python: a backslash escapes no brace of an f-string', () {
    for (final prefix in const ['f', 'rf']) {
      _expectCode('python', '$prefix"\\{c}" if c in "^{" else 0');
      expect(
        _lex('python', '$prefix"\\{c}"').single,
        contains((TokenKind.interpolation, '{')),
      );
    }
  });

  test('ruby: quoted heredoc labels, character literals, :/', () {
    for (final source in const [
      "module_eval(<<'.,.,', 'parser.y', 20)\n  it's\n.,.,",
      'x = "#{<<-"a;"}\\n#{<<-"b;".chomp}"\n  a;\n  it\'s\n  b;',
      'if ref[1] == ?#\n',
      'in ?`',
      'in ?/',
      'def /(x); memberwise(:/, x) end',
      'inject(:%)',
      'x.reduce(:<<)',
    ]) {
      _expectCode('ruby', source);
    }
    _expectCode('ruby', 'a.empty? ?"x" : "y"');
    expect(_kind('ruby', 'x = a ?b :/c/', 0, 'c'), TokenKind.regex);
  });

  test('ruby: << after a name appends a string that is no label', () {
    for (final source in const [
      'out <<", " unless out.empty?',
      r'buf <<"\n"',
      "line <<' '",
      'f(x)<<"EOS"',
      'line<<"EOS"',
    ]) {
      final lines = _lex('ruby', '$source\nzz = 1');
      expect(lines[1].last, (TokenKind.number, '1'), reason: source);
    }
    for (final source in const [
      'puts <<"EOS"',
      "puts <<'sql'",
      'raw <<"eof"',
      "module_eval <<'.,.,', 'parser.y', 20",
      'class_eval <<"end_eval", __FILE__',
      'x = <<"text"',
      'f(<<"text")',
      'return <<"text"',
      'puts <<-"text"',
      "puts <<~' '",
    ]) {
      final lines = _lex('ruby', '$source\nzz = 1');
      expect(lines[1].single.$1, TokenKind.string, reason: source);
    }
  });

  test('ruby: operator names, prefix ! and character literals', () {
    for (final source in [
      'def /(o) end',
      'def `(c)\nend',
      'def self.%(o) end',
      'x = !/"/.match(y)',
      'y = ?"',
      r"y = [?', ?\n]",
    ]) {
      _expectCode('ruby', source);
    }
    expect(
      _kind('ruby', 'x = y ?"a" : "b"', 0, 'a'),
      TokenKind.string,
    );
    _expectCode('ruby', 'x = y ?" " : ""');
  });

  test('makefile: define NAME = opens a block', () {
    final lines = _lex('makefile', 'define X =\n  a\nendef\nB=1');
    expect(lines[2], [(TokenKind.keyword, 'endef')]);
    expect(lines[0].first, (TokenKind.keyword, 'define'));
    expect(_kind('makefile', 'define = 1', 0, 'define'), TokenKind.key);
  });

  test(r'nix: $${ is literal text', () {
    for (final source in ["x = ''\n  \$\${PATH}\n'';", r'x = "$${a}";']) {
      expect(
        _lex('nix', source).expand((l) => l).map((t) => t.$1),
        isNot(contains(TokenKind.interpolation)),
      );
    }
  });

  test('haskell: numeric character escapes are one token', () {
    final line = _lex('haskell', r"c = ['\x41', '\65', '\NUL']")[0];
    for (final escape in [r'\x41', r'\65', r'\NUL']) {
      expect(line, contains((TokenKind.escape, escape)));
    }
  });

  test('powershell: a backtick escapes a quote outside strings', () {
    for (final source in ['echo `"hi', "echo don`'t"]) {
      _expectCode('powershell', source, word: r'$zz');
    }
  });

  test(r'lua: \z with trailing blanks continues the string', () {
    final lines = _lex('lua', 'x = "a\\z   \n  b"\ny = 1');
    expect(lines[1], [(TokenKind.string, '  b"')]);
  });

  test('yaml: block indent is measured from a leading anchor', () {
    final lines = _lex('yaml', '- &a key: |\n    a: "b\nd: 1');
    expect(lines[1].last, (TokenKind.string, 'a: "b'));
    expect(lines[2], contains((TokenKind.key, 'd')));
  });

  test('dockerfile: a shell test is not the JSON exec form', () {
    for (final test in ['[ -f /x ]', r'[ "$X" = y ]', r'[[ -n $X ]]']) {
      expect(
        _lex('dockerfile', 'RUN $test && echo hi')[0],
        contains((TokenKind.punctuation, test.startsWith('[[') ? '[[' : '[')),
        reason: test,
      );
    }
    expect(_kind('dockerfile', 'CMD ["a", "b"]', 0, 'a'), TokenKind.string);
  });

  test('http: a request line without a method', () {
    final lines = _lex('http', 'https://example.com/a\nAccept: */*');
    expect(lines[0], [(TokenKind.string, 'https://example.com/a')]);
    expect(lines[1].first, (TokenKind.key, 'Accept'));
  });

  test('fuzz: skipLine and ASCII bytes agree with lexLine', () {
    const names =
        'bash ruby yaml toml ini dotenv dockerfile sql makefile powershell '
        'lua nix assembly http hcl haskell ocaml r log just diff meson ld '
        'gitignore gomod cmake elixir perl fsharp reason';
    const fragments = [
      '((', '))', r'$((', r'$(', '(', ')', '{', '}', '[', ']', '[[', '=(', //
      '{{', '}}', '"', "'", '`', '"""', "'''", "''", r'\', r'$', r'${', '#{',
      '<<', '<<-', '<<~', 'EOF', 'A', ' ', ' ', ' ', '\t', '\n', '\n', '\n',
      '#', '//', '/*', '*/', '--', '--[[', ']]', '[=[', ']=]', '(*', '*)',
      '(*)', '{-', '-}', '{|', '|}', '<#', '#>', '@"', '"@', '=begin', '=end',
      '=head1', '=cut', 'define', 'endef', ':', ';', '=', '|', '>', '&', '~',
      '%', 'r"(', ')"', "f'''", 'case', 'esac', 'in', 'x', '1', '-', '+', '?',
      '!', '@', '.', ',', 's', 'y', 'm', 'q', 'qq', 'qw', 'tr', '=>', '->',
      '###', 'GET ', 'https://', 'Content-Type: json', 'FROM', 'RUN ',
      'COPY ', '# escape=`', 'if', 'def', 'end', '~r', '@doc ', r'$tag$',
      r'$$', '@@ -1 +1 @@', 'require (',
    ];
    for (final name in names.split(' ')) {
      final rng = Random(name.length * 31 + name.codeUnitAt(0));
      for (var n = 0; n < 700; n++) {
        _lex(
          name,
          [
            for (var i = rng.nextInt(25); i >= 0; i--)
              fragments[rng.nextInt(fragments.length)],
          ].join(),
        );
      }
    }
  });
}
