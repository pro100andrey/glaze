import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:test/test.dart';

void _assertSkipMatches(Language lang, String source) {
  final lines = source.split('\n');
  final states = StateTable();
  final sFull = TokenScanner('', states);
  final sSkip = TokenScanner('', states)..skipTokens = true;
  var stFull = StateId.root;
  var stSkip = StateId.root;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].endsWith('\r')
        ? lines[i].substring(0, lines[i].length - 1)
        : lines[i];
    sFull.reset(line, first: i == 0);
    sSkip.reset(line, first: i == 0);
    stFull = lang.lexer.lexLine(sFull, stFull);
    stSkip = lang.lexer.skipLine(sSkip, stSkip);
    expect(stSkip, stFull, reason: '${lang.name} line $i: $line');
  }
}

void main() {
  test('registers all 14 core languages in LanguageRegistry.standard', () {
    const core = [
      cLanguage,
      cppLanguage,
      csharpLanguage,
      javaLanguage,
      kotlinLanguage,
      groovyLanguage,
      swiftLanguage,
      dartLanguage,
      javascriptLanguage,
      typescriptLanguage,
      rustLanguage,
      goLanguage,
      gomodLanguage,
      pythonLanguage,
    ];
    expect(languages.length, greaterThanOrEqualTo(core.length));
    for (final lang in core) {
      expect(LanguageRegistry.standard.byName(lang.name), same(lang));
    }
    for (final ext in ['cppm', 'ixx', 'mpp', 'ccm', 'cxxm', 'c++m']) {
      expect(
        LanguageRegistry.standard.forFile('mod.$ext'),
        same(cppLanguage),
        reason: 'extension .$ext',
      );
    }
    expect(
      LanguageRegistry.standard.forFile('go.work.sum'),
      same(gomodLanguage),
    );
  });

  test('highlights docComment and interpolation in Dart, JS, Rust, Swift', () {
    final dartSnap = dartLanguage.highlight(
      '/// Doc line\n/** Block doc */\nfinal s = "hi \${x + 1}";\n',
    );
    expect(dartSnap.runsOf(0).single.kind, TokenKind.docComment);
    expect(dartSnap.runsOf(1).single.kind, TokenKind.docComment);
    expect(
      dartSnap.runsOf(2).where((r) => r.kind == TokenKind.interpolation).length,
      2,
    );

    final jsSnap = typescriptLanguage.highlight(
      '/** JSDoc */\nconst msg = `v=\${n}`; const el = <div id="a">{n}</div>;\n',
    );
    expect(jsSnap.runsOf(0).single.kind, TokenKind.docComment);
    expect(
      jsSnap.runsOf(1).any((r) => r.kind == TokenKind.interpolation),
      isTrue,
    );
    expect(jsSnap.runsOf(1).any((r) => r.kind == TokenKind.tag), isTrue);

    final rustSnap = rustLanguage.highlight(
      "/// doc\n//! inner\nfn f<'a>(s: &'a str) { println!(r#\"hi\"#); }\n",
    );
    expect(rustSnap.runsOf(0).single.kind, TokenKind.docComment);
    expect(rustSnap.runsOf(1).single.kind, TokenKind.docComment);
    expect(rustSnap.runsOf(2).any((r) => r.kind == TokenKind.type), isTrue);
    expect(rustSnap.runsOf(2).any((r) => r.kind == TokenKind.string), isTrue);

    final swiftSnap = swiftLanguage.highlight(
      r'let s = #"hello \#(name) world"#',
    );
    expect(
      swiftSnap.runsOf(0).any((r) => r.kind == TokenKind.interpolation),
      isTrue,
    );
  });

  test('highlights Go //go: directives, Python f-strings, C++ raw strings', () {
    final goSnap = goLanguage.highlight(
      '//go:generate echo hi\nfunc main() { s := `a\nb` }\n',
    );
    expect(goSnap.runsOf(0).single.kind, TokenKind.annotation);
    expect(goSnap.runsOf(1).any((r) => r.kind == TokenKind.string), isTrue);

    final pySnap = pythonLanguage.highlight(
      's = rf"hi {user!r:>10}"\n@dec\ndef f(): pass\n',
    );
    expect(
      pySnap.runsOf(0).any((r) => r.kind == TokenKind.interpolation),
      isTrue,
    );
    expect(pySnap.runsOf(1).single.kind, TokenKind.annotation);
    expect(pySnap.runsOf(2).any((r) => r.kind == TokenKind.function), isTrue);

    final cppSnap = cppLanguage.highlight(
      'auto s = R"tok(line1\n)line2\n)tok";\n[[nodiscard]] int f();\n',
    );
    expect(cppSnap.runsOf(0).any((r) => r.kind == TokenKind.string), isTrue);
    expect(cppSnap.runsOf(1).single.kind, TokenKind.string);
    expect(
      cppSnap.runsOf(3).any((r) => r.kind == TokenKind.annotation),
      isTrue,
    );
  });

  test('skipLine matches lexLine across multiline constructs', () {
    const samples = [
      (
        cLanguage,
        '/* open\nstill comment */\n#include <stdio.h>\n// cont\\\nmore\n',
      ),
      (
        cppLanguage,
        'auto r = R"end(\nraw /* not comment */\n)end";\nstd::cout << 1;\n',
      ),
      (
        csharpLanguage,
        'var s = \$\$"""\nhello {{x + "a"}}\n""";\n/// doc',
      ),
      (
        javaLanguage,
        '/** doc\n * line */\nString s = """\nhello\n""";\n',
      ),
      (
        kotlinLanguage,
        '/* outer /* inner */\nstill */\nval s = """\n\$x \${1 + 2}\n"""\n',
      ),
      (
        groovyLanguage,
        "#!/usr/bin/env groovy\n'''\nmulti\n'''\n\"\$a.b \${c}\"\n",
      ),
      (
        swiftLanguage,
        '/* a /* b */\nc */\nlet s = """\n\\(1 + 2)\n"""\n',
      ),
      (
        dartLanguage,
        '/** doc /* nested */\nend */\nfinal s = \'\'\'\nhi \${"a\nb"}\n\'\'\';\n'
            'const параметр"""raw?\n\${1 + 2}\n""";\n',
      ),
      (
        javascriptLanguage,
        '/** doc\n */\nconst r = /a[/*]b/g;\nconst t = `a\n\${`b\n`}\n`;\n',
      ),
      (
        typescriptLanguage,
        'const x = <string>v;\nconst el = <div>\n{1 + 2}\n</div>;\n',
      ),
      (
        rustLanguage,
        '/*! doc /* nested */\n*/\nlet s = r##"\nhi "# there\n"##;\n',
      ),
      (
        goLanguage,
        '/* block\ncomment */\ns := `\nraw line\n`\n',
      ),
      (
        gomodLanguage,
        'module example.com/a\nrequire (\n  example.com/b v1.2.3\n)\n',
      ),
      (
        pythonLanguage,
        's = f"""\nhello {x:>{w}}\n"""\n"cont\\\nline"\n',
      ),
    ];
    for (final (lang, sample) in samples) {
      _assertSkipMatches(lang, sample);
    }
  });
}
