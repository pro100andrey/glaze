/// Regression tests for the audit of the C-family, web, and markup lexers.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:test/test.dart';

/// Lexes [source] line by line, asserting that `skipLine` ends every line in
/// the same state as `lexLine`, and returns one `text:kind` list per line
/// (blank plain tokens omitted) with the state ending the last line.
(List<List<String>>, StateId) _lex(Language language, String source) {
  final states = StateTable();
  final full = TokenScanner('', states);
  final skip = TokenScanner('', states);
  var state = StateId.root;
  final out = <List<String>>[];
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    full.reset(lines[i], first: i == 0);
    skip.reset(lines[i], first: i == 0);
    final end = language.lexer.lexLine(full, state);
    expect(
      language.lexer.skipLine(skip, state),
      end,
      reason: 'skipLine on "${lines[i]}"',
    );
    final tokens = <String>[];
    var from = 0;
    final packed = full.packed;
    for (var t = 0; t < packed.count; t++) {
      final to = packed.tokenEnd(t);
      final text = lines[i].substring(from, to);
      from = to;
      if (text.trim().isNotEmpty) {
        tokens.add('${text.trim()}:${packed.tokenKind(t).name}');
      }
    }
    if (from < lines[i].length && lines[i].substring(from).trim().isNotEmpty) {
      tokens.add('${lines[i].substring(from).trim()}:plain');
    }
    out.add(tokens);
    state = end;
  }
  return (out, state);
}

const _after = 'const after = 1;';

/// Asserts that the last line of [source] is read as a plain declaration.
void _expectRecovers(Language language, String source) {
  final (lines, state) = _lex(language, '$source\n$_after');
  expect(lines.last.first, 'const:keyword', reason: source);
  expect(state, StateId.root, reason: source);
}

void main() {
  group('TypeScript', () {
    test('skipLine agrees on a generic call of a contextual keyword', () {
      _expectRecovers(typescriptLanguage, 'const u = from<User>(x);');
      _expectRecovers(
        typescriptLanguage,
        'class A {\n  get<Key>(k: Key): void {}\n'
        '  set<TValue>(v: TValue) {}\n}',
      );
      _expectRecovers(typescriptLanguage, r'const s = `${as<>(1)}`;');
    });

    test('reads generics and casts as types, not JSX', () {
      for (final source in const [
        'const f = <T extends unknown>(x: T) => x;',
        'const f = <TKey extends keyof T,>(k: TKey) => k;',
        'const f = <const T extends string>(k: T) => k;',
        'const f = <Props = object>(p: Props) => <div />;',
        "const e = <HTMLInputElement>document.getElementById('a');",
        'const e = <HTMLElement | null>document.body;',
        'type Fn = <TArgs>(a: TArgs) => void;',
        'const t = <const>["x"];',
        'const s = <State>{};',
        'const n = <Foo>bar as Baz;',
        'const n = <Foo>bar',
        'const n = <Foo>BAR',
        'const n = <Foo>bar!',
        'const n = f(<Foo>bar, <Baz>Qux, z);',
        'const n = [\n  <Foo>bar,\n  <Foo>Bar.baz,\n];',
        'const n = <Foo>bar < 2;',
        'const n = a ? <Foo>b : c;',
        'const n = <HTMLElement>await q();',
        'const n = <Foo>new Bar();',
        'const n = <Foo>typeof x;',
        'const n = <Foo>function f() {};',
        'const n = <Foo><unknown>x;',
        'const n = <Foo><Bar>x;',
        'const n = <Foo><Bar<Baz>>x;',
        'const n = <Foo> x;',
        'const n = <Foo>-1 + <Foo>!x;',
        'const n = <Foo>{\n  a: 1,\n};',
        'const n = <Foo>{ ...a, b };',
        'const n = <Foo>/a b/.exec(c);',
      ]) {
        _expectRecovers(typescriptLanguage, source);
      }
    });

    test('still reads JSX elements', () {
      for (final source in const [
        'const a = <p>(none)</p>;',
        'const a = <Text>(optional)</Text>;',
        'const a = <Title>Welcome</Title>;',
        'const a = <T>hello</T>;',
        'const a = (\n  <Title>Welcome home\n  </Title>\n);',
        'const a = (\n  <Button>\n    Save\n  </Button>\n);',
      ]) {
        final (lines, state) = _lex(typescriptLanguage, '$source\n$_after');
        expect(state, StateId.root, reason: source);
        expect(
          lines
              .expand((l) => l)
              .any((t) => t.startsWith('</') && t.endsWith(':punctuation')),
          isTrue,
          reason: source,
        );
      }
    });

    test('TSX reads every tag as an element and no cast', () {
      for (final source in const [
        'const a = (<Text>Hello\n</Text>);',
        'const a = (<Text>hello\n</Text>);',
        'const a = <Label>Name:\n</Label>;',
        'const a = <Label>Name: {name}\n</Label>;',
        'const a = <Text>Hello, world\n</Text>;',
        'const a = <Text>Hello!\n</Text>;',
        "const a = <Text>Don't\n</Text>;",
        'const a = <Text>Hello {name}\n</Text>;',
        'const a = <Text>Version 2\n</Text>;',
        'const a = <Text>see <b>this</b>\n</Text>;',
        'const a = <Count>5 items\n</Count>;',
        'const a = <Label>"quoted"\n</Label>;',
        'const a = <Menu.Item>(x)\n</Menu.Item>;',
        'const a = <Label>name\n</Label>;',
      ]) {
        final (lines, state) = _lex(tsxLanguage, '$source\n$_after');
        expect(state, StateId.root, reason: source);
        expect(
          lines[1].first,
          allOf(startsWith('</'), endsWith(':punctuation')),
          reason: source,
        );
      }
      for (final source in const [
        'const f = <T,>(x: T) => x;',
        'const f = <T extends unknown>(x: T) => x;',
        'const f = <const T extends string>(k: T) => k;',
        'const f = <Props = object>(p: Props) => <div />;',
      ]) {
        _expectRecovers(tsxLanguage, source);
      }
      final standard = LanguageRegistry.standard;
      expect(standard.byName('tsx'), tsxLanguage);
      expect(standard.byFile('app.tsx'), tsxLanguage);
      expect(standard.byFile('app.ts'), typescriptLanguage);
      final (vue, _) = _lex(
        vueLanguage,
        '<script lang="tsx">\nconst a = <Count>5 items\n</Count>;\n</script>',
      );
      expect(vue[2].first, '</:punctuation');
    });

    test('keeps an extends attribute on an element', () {
      final (lines, state) = _lex(
        typescriptLanguage,
        'const a = <Foo extends={x} />;',
      );
      expect(lines.single, contains('extends:attribute'));
      expect(state, StateId.root);
    });

    test('comments inside a JSX tag do not open strings or close tags', () {
      for (final comment in const [
        "// don't remove this",
        '/* a > b */',
        "/* it's\n    two > lines */",
      ]) {
        final source =
            'const a = (\n  <input\n    $comment\n    value={x}\n  />\n);';
        _expectRecovers(javascriptLanguage, source);
        final (lines, _) = _lex(javascriptLanguage, source);
        expect(lines[2].single, endsWith(':comment'), reason: comment);
      }
    });

    test('divides after a non-null assertion', () {
      final (lines, _) = _lex(typescriptLanguage, 'y = total! / count / 2;');
      expect(lines.single.where((t) => t.endsWith(':regex')), isEmpty);
      final (negated, _) = _lex(typescriptLanguage, "if (a) !/'/.test(s);");
      expect(negated.single, contains("/'/:regex"));
    });

    test('reads a regex after an if, while, or for head', () {
      for (final source in const [
        "if (a) /foo'bar/.test(s);",
        "while (f(x)) /'/.exec(s);",
      ]) {
        final (lines, _) = _lex(javascriptLanguage, source);
        expect(
          lines.single.any((t) => t.endsWith(':regex')),
          isTrue,
          reason: source,
        );
      }
      final (lines, _) = _lex(javascriptLanguage, 'x = (a) / 2 / f(b) / 3;');
      expect(lines.single.where((t) => t.endsWith(':regex')), isEmpty);
    });
  });

  test('Svelte and Astro comments in braces close on the same line', () {
    for (final comment in const [
      "{/* don't render yet */}",
      "{ // isn't sorted\n}",
      "{// isn't sorted\n}",
    ]) {
      final (lines, state) = _lex(
        svelteLanguage,
        '<main>\n  $comment\n  <p>hi</p>\n</main>',
      );
      expect(state, StateId.root, reason: comment);
      expect(lines.last, contains('main:tag'), reason: comment);
    }
    final (lines, _) = _lex(svelteLanguage, '{#if a}\n{/if}');
    expect(lines.last, contains('/if:keyword'));
  });

  group('Markdown', () {
    test('a fence inside a block quote closes', () {
      final (lines, state) = _lex(
        markdownLanguage,
        '> ```js\n> const a = 1;\n> ```\n# Heading',
      );
      expect(lines[1], contains('const:keyword'));
      expect(lines[3].single, '# Heading:markupHeading');
      expect(state, StateId.root);
    });

    test('a fence ends with its block quote', () {
      for (final gap in const ['', 'text']) {
        final (lines, _) = _lex(
          markdownLanguage,
          '> > ```js\n> > let a;\n$gap\n# Heading',
        );
        expect(lines.last.single, '# Heading:markupHeading', reason: gap);
      }
    });

    test('indented code does not open a fence, a list item does', () {
      final (lines, state) = _lex(
        markdownLanguage,
        'Text\n\n    ```\n    example\n\n# Heading',
      );
      expect(lines.last.single, '# Heading:markupHeading');
      expect(state, StateId.root);
      final (nested, _) = _lex(
        markdownLanguage,
        '1. Step\n\n    ```js\n    const a = 1;\n    ```\ndone',
      );
      expect(nested[3], contains('const:keyword'));
    });

    test('an indented fence of a known language opens in MDX markup', () {
      final (lines, state) = _lex(
        markdownLanguage,
        '<Tabs>\n    <TabItem>\n    ```js\n    const a = 1;\n    ```\n'
        '    </TabItem>\n</Tabs>',
      );
      expect(lines[3], contains('const:keyword'));
      expect(state, StateId.root);
    });

    test('a PHP fence without an opening tag is PHP', () {
      final (lines, state) = _lex(
        markdownLanguage,
        '```php\n\$x = new Foo();\n```\n```php\n<?php echo 1; ?>\n'
        '<p>x</p>\n```',
      );
      expect(lines[1], contains('new:keyword'));
      expect(lines[4], contains('echo:keyword'));
      expect(lines[5], contains('p:tag'));
      expect(state, StateId.root);
    });

    test('claims R Markdown files', () {
      expect(markdownLanguage.extensions, contains('rmd'));
    });
  });

  test('comments do not decide what a declaration is', () {
    final (lines, _) = _lex(
      cssLanguage,
      "@media x {\n  a:hover /* don't */ { content: 'x'; }\n}",
    );
    expect(lines[1].first, startsWith('a'));
    expect(lines[1].first, isNot(endsWith(':property')));
    expect(lines[1], contains('content:property'));
  });

  test('stops inside strings do not decide what a declaration is', () {
    for (final source in const [
      '.a { content:" // "; }',
      '.a { content:"{"; }',
      r".a { content:'\'{'; }",
      ".a { content:it's; }",
      ".a { content: b /* don't; */; }",
    ]) {
      final (lines, _) = _lex(cssLanguage, source);
      expect(lines.single, contains('content:property'), reason: source);
    }
  });

  test('typescript: a regular expression may follow void', () {
    const source = r'void /a\/*/.test(x);';
    final states = StateTable();
    final lexed = TokenScanner(source, states);
    final skipped = TokenScanner(source, states)..skipTokens = true;
    const lexer = typescriptLanguage;
    expect(lexer.lexer.lexLine(lexed, StateId.root), StateId.root);
    expect(lexer.lexer.skipLine(skipped, StateId.root), StateId.root);
    final (lines, _) = _lex(typescriptLanguage, source);
    expect(lines.single, contains(r'/a\/*/:regex'));
  });

  test('css: a value in an attribute selector is a string in any quotes', () {
    for (final value in ['"x"', "'x'", '"a]b"']) {
      final (lines, _) = _lex(cssLanguage, 'a[href=$value i] { }');
      expect(lines.single, contains('$value:string'));
      expect(lines.single, contains('=:operator'));
    }
  });

  test('a lone CSS apostrophe leaves the end of its declaration alone', () {
    final (lines, state) = _lex(
      cssLanguage,
      "a::after { content: it's; color: red }\nb { c: d }",
    );
    expect(lines[0], contains('color:property'));
    expect(lines[1], containsAllInOrder(['b:selector', 'c:property']));
    expect(state, StateId.root);
    final (typing, _) = _lex(cssLanguage, "a { content: 'abc def");
    expect(typing.single.last, "'abc def:string");
  });

  test('SCSS line comments leave the following lines alone', () {
    for (final comment in const [
      '// see src/*.scss for details',
      '  // .old { display: none',
      "// don't use",
      '  color: red; // a { b',
      '  color: red // {',
    ]) {
      final (lines, state) = _lex(
        scssLanguage,
        '.a {\n$comment\n}\n.b { c: d }',
      );
      expect(lines[1].last, endsWith(':comment'), reason: comment);
      expect(lines.last.first, '.b:selector', reason: comment);
      expect(state, StateId.root, reason: comment);
    }
    final (lines, _) = _lex(
      scssLanguage,
      'a { b:url(//x.test/i.png); }\n@import url(//x.test/a.css);',
    );
    expect(
      lines.expand((l) => l).where((t) => t.endsWith(':comment')),
      isEmpty,
    );
  });

  test('plain CSS has no line comments', () {
    final (lines, state) = _lex(
      cssLanguage,
      '.a{//zoom:1;}.b{color:red}\n.c{d:e}',
    );
    expect(lines[0], containsAllInOrder(['.b:selector', 'color:property']));
    expect(lines[1], containsAllInOrder(['.c:selector', 'd:property']));
    expect(state, StateId.root);
    final standard = LanguageRegistry.standard;
    expect(standard.byName('less'), scssLanguage);
    expect(standard.byFile('a.scss'), scssLanguage);
    expect(standard.byFile('a.css'), cssLanguage);
    for (final lang in const ['scss', 'LESS']) {
      final (vue, _) = _lex(
        vueLanguage,
        '<style lang="$lang">\n// it is\n</style>\n<style>\n// a { b: c }',
      );
      expect(vue[1].single, '// it is:comment');
      expect(vue[4], contains('b:property'));
    }
  });

  test('Swift runs of # are consumed in linear time', () {
    final watch = Stopwatch()..start();
    _lex(swiftLanguage, '#' * maxTokenizedLineLength);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    final (lines, _) = _lex(swiftLanguage, '##"a"## + 1');
    expect(lines.single.first, '##"a"##:string');
  });

  test('Dart and Python quote runs are consumed in linear time', () {
    for (final language in const [dartLanguage, pythonLanguage]) {
      final watch = Stopwatch()..start();
      _lex(language, "'" * maxTokenizedLineLength);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    }
  });

  test('C# interpolations may lack a closing brace while being typed', () {
    for (final source in [
      'var s = \$\$"""\n{{x}',
      r'var s = $$""" {{x}',
      'var s = \$\$"""\n{{x\n} y',
    ]) {
      final (lines, _) = _lex(csharpLanguage, source);
      expect(lines.last, contains('}:interpolation'), reason: source);
    }
    final (lines, _) = _lex(csharpLanguage, 'var s = \$\$"""\n{{x}} y');
    expect(lines.last, contains('}}:interpolation'));
  });

  test('C# raw strings close with as many quotes as opened them', () {
    final (lines, state) = _lex(
      csharpLanguage,
      'var s = """"\n  has """ inside\n  """";\nvar after = 1;',
    );
    expect(lines[1].single, 'has """ inside:string');
    expect(lines[3].first, 'var:keyword');
    expect(state, StateId.root);
  });

  test('extra quotes before a closing triple quote are content', () {
    for (final language in const [kotlinLanguage, scalaLanguage]) {
      final (lines, _) = _lex(language, 'val s = """say "hi"""" + x');
      expect(lines.single.last, 'x:plain', reason: language.name);
    }
  });

  test('JSON5 single-quoted strings hide comment markers', () {
    final (lines, state) = _lex(
      jsonLanguage,
      "{\n  include: ['src/**/*.ts', 'a/*b'],\n  'k': 1,\n}",
    );
    expect(lines[1], contains("'a/*b':string"));
    expect(lines[2].first, "'k':key");
    expect(state, StateId.root);
  });

  test('C and C++ digit separators stay inside the number', () {
    for (final language in const [cLanguage, cppLanguage, objcLanguage]) {
      final (lines, _) = _lex(
        language,
        "a = 1'000'000 + 0xFF'FFu + 1'0.5e+1'0;",
      );
      expect(
        lines.single.where((t) => t.endsWith(':number')),
        ["1'000'000:number", "0xFF'FFu:number", "1'0.5e+1'0:number"],
        reason: language.name,
      );
    }
  });

  test('C strings continue after a trailing backslash', () {
    final (lines, state) = _lex(cLanguage, 's = "abc \\\ndef";\nint z;');
    expect(lines[1].first, 'def":string');
    expect(lines[2].first, 'int:type');
    expect(state, StateId.root);
  });

  test('C++ attributes and ObjC directives agree in skipLine', () {
    _lex(cppLanguage, '[[/*]]\nint a;');
    _lex(cppLanguage, '[[//]]\\\nint a;');
    _lex(objcLanguage, '@interface.R"(\nint a;');
  });

  test('protobuf text format comments start with #', () {
    final (lines, _) = _lex(protobufLanguage, "# it's here\nname: \"x\" # y");
    expect(lines[0].single, "# it's here:comment");
    expect(lines[1].last, '# y:comment');
  });

  test('a PHP attribute spans nested brackets', () {
    final (lines, _) = _lex(phpLanguage, "<?php\n#[Attr(['a]', 'b'])] class A");
    expect(lines[1].first, "#[Attr(['a]', 'b'])]:annotation");
  });

  test('seeded fragments: skipLine and ASCII bytes agree', () {
    const common = [
      ' ', ' ', 'a', 'A', 'foo', '1', '.', ',', ';', ':', '(', ')', '{', '}', //
      '[', ']', '<', '>', '/', '*', '=', '+', '-', '!', '?', '&', '|', '#', '@',
      r'$', r'\', '"', "'", '`', '\n', '\n', '_', 'é', '\t',
    ];
    const extra = <Language, List<String>>{
      javascriptLanguage: ['//', '/*', '*/', r'${', '</', '/>', '<div', 'if'],
      typescriptLanguage: [
        '<T', 'extends ', 'as', 'from', 'get', '</', '/>', '//', '/*', '*/', //
        r'${', '`', 'const ',
      ],
      htmlLanguage: ['<script>', '</script>', '<style>', '<!--', '-->'],
      vueLanguage: ['<script lang="ts">', '</script>', '{{', '}}', '//'],
      svelteLanguage: ['{#if ', '{/', '//', '/*', '*/', '<script>', '---'],
      phpLanguage: ['<?php', '?>', '#[', '<<<E', 'E;', '//', '/*', '*/'],
      markdownLanguage: ['```', '```php', '```js', '> ', '- ', '    ', '<!--'],
      cssLanguage: ['//', '/*', '*/', 'url(', 'a:', '@media'],
      scssLanguage: ['//', '/*', '*/', 'url(', 'a:', '@mixin'],
      jsonLanguage: ['//', '/*', '*/', '"a":'],
      cLanguage: ["1'0", '//', '/*', '*/', '#include ', 'u8'],
      cppLanguage: ["1'0", '[[', ']]', 'R"(', ')"', '//', '/*', '*/'],
      objcLanguage: ['@interface', 'R"(', '@"', '//', '/*'],
      csharpLanguage: ['"""', '""""', r'$"""', '@"', '{{', '//', '/*'],
      kotlinLanguage: ['"""', r'${', '/*', '*/', '//'],
      swiftLanguage: ['##', '"""', '#"', '"#', r'\(', '/*', '//'],
      dartLanguage: ['"""', "'''", "''''", r'${', '/*', '*/', 'r"'],
      pythonLanguage: ['"""', "'''", "''''", 'f"', '{', '}'],
      protobufLanguage: ['//', '/*', '*/'],
    };
    final random = Random(7);
    final states = StateTable();
    final full = TokenScanner('', states);
    final skip = TokenScanner('', states);
    final bytes = TokenScanner('', states);
    for (final MapEntry(key: language, value: own) in extra.entries) {
      final fragments = [...common, ...own, ...own, ...own];
      for (var round = 0; round < 700; round++) {
        final source = [
          for (var i = random.nextInt(30); i >= 0; i--)
            fragments[random.nextInt(fragments.length)],
        ].join();
        final lines = source.split('\n');
        var state = StateId.root;
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          final reason =
              '${language.name} line $i of ${Uri.encodeFull(source)}';
          full.reset(line, first: i == 0);
          skip.reset(line, first: i == 0);
          final end = language.lexer.lexLine(full, state);
          if (language.lexer.skipLine(skip, state) != end) {
            fail('skipLine differs: $reason');
          }
          if (line.codeUnits.every((c) => c < 128)) {
            final data = Uint8List.fromList(line.codeUnits);
            bytes.resetAsciiBytes(data, 0, data.length, first: i == 0);
            if (language.lexer.lexLine(bytes, state) != end ||
                bytes.packed.toTokens(line).join() !=
                    full.packed.toTokens(line).join()) {
              fail('bytes differ: $reason');
            }
          }
          state = end;
        }
      }
    }
  });
}
