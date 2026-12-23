// The golden strings are cut between two tags, where no space belongs.
// ignore_for_file: missing_whitespace_between_adjacent_strings

import 'dart:convert';
import 'dart:math';

import 'package:glaze/glaze.dart';
import 'package:glaze/html.dart';
import 'package:glaze/lexer.dart';
import 'package:test/test.dart';

import '../detect/corpus.dart';
import '../detect/tuning.dart';

/// Fixtures of the languages that the detector's samples do not cover.
const _more = <String, String>{
  'gomod': 'module example.com/a\ngo 1.24\nrequire x/y v1.0.0 // indirect\n',
  'assembly': '.globl main\nmain:\n  mov \$1, %eax # "<&>"\n  ret\n',
  'ld': 'SECTIONS\n{\n  . = 0x1000;\n  .text : { *(.text) } /* <&> */\n}\n',
  'glsl': '#version 450\nvoid main() { if (a < b && c > 0) discard; }\n',
  'wgsl': '@fragment\nfn f() -> @location(0) vec4<f32> { return v; }\n',
  'just': 'build target="a&b":\n  echo "<{{target}}>" > out\n',
  'reason': 'let f = (x) => x > 1 && x < 9; /* "&" */\n',
  'vue':
      '<template><p :a="1 < 2">&amp;</p></template>\n'
      '<script setup>const a = "<b>";</script>\n',
  'svelte': '<script>let n = 0;</script>\n<b on:click={() => n++}>{n}</b>\n',
  'meson': "project('a', 'c')\nexecutable('a<b>', 'main.c') # &\n",
  'gitignore': '# "<&>"\n*.log\n!keep.log\nbuild/\n',
};

/// Markup, references, and line breaks of every kind.
const _hostile =
    '"</span><script>alert(1)</script>"\r\n'
    "// &amp; &lt; ' \u0000 \uD800 x \uDC00 😀\r"
    '\n\r\r\n</pre> <!-- &\r';

String _lineFeeds(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

/// The text content of [html], made of the tags and references the renderer
/// writes. Anything else fails the test.
String _undo(String html) {
  final out = StringBuffer();
  var open = false;
  var i = 0;
  while (i < html.length) {
    final c = html[i];
    if (c == '<') {
      final close = html.indexOf('>', i);
      final tag = html.substring(i, close + 1);
      if (tag == '</span>') {
        expect(open, isTrue, reason: 'no span is open');
        open = false;
      } else {
        expect(open, isFalse, reason: 'spans do not nest');
        open = true;
        // One attribute, closed by the quote before `>`.
        final eq = tag.indexOf('="');
        expect(['<span class', '<span style'], contains(tag.substring(0, eq)));
        expect(tag.indexOf('"', eq + 2), tag.length - 2, reason: tag);
      }
      i = close + 1;
      continue;
    }
    if (c == '&') {
      final end = html.indexOf(';', i);
      out.write(
        const {'&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"'}[html
            .substring(i, end + 1)],
      );
      i = end + 1;
      continue;
    }
    expect(c, isNot(anyOf('>', '"', '\r')));
    if (c == '\n') {
      expect(html.substring(0, i).endsWith('<span'), isFalse);
    }
    out.write(c);
    i++;
  }
  expect(open, isFalse, reason: 'a span is left open');
  return out.toString();
}

/// Marks a span for a few kinds and none for the rest.
final _styles = TokenTable<String>('', const {
  TokenKind.keyword: 'color:red',
  TokenKind.string: 'color:green',
  TokenKind.comment: 'color:gray',
});

final TokenTable<String> _plainStyles = _styles.copyWith(const {
  TokenKind.plain: 'color:blue',
});

/// Each character is a token of its own, so a surrogate pair is cut in two.
final class _UnitLexer implements Lexer {
  const _UnitLexer();

  @override
  StateId lexLine(TokenScanner scanner, StateId state) {
    var keyword = true;
    for (var end = 1; end <= scanner.length; end++) {
      scanner.emit(keyword ? TokenKind.keyword : TokenKind.string, end);
      keyword = !keyword;
    }
    return state;
  }

  @override
  StateId skipLine(TokenScanner scanner, StateId state) => state;
}

/// Keeps every write apart, as a sink that encodes each one does.
final class _Writes implements StringSink {
  final writes = <String>[];

  @override
  void write(Object? object) => writes.add('$object');

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      write(objects.join(separator));

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void writeln([Object? object = '']) => write('$object\n');
}

void _expectText(Language language, String source, {String? reason}) {
  final h = language.highlight(source);
  final text = _lineFeeds(source);
  for (final styles in [null, _styles, _plainStyles]) {
    expect(_undo(renderHtml(h, styles: styles)), text, reason: reason);
  }
}

void main() {
  final samples = {...tuning, ...corpus, ..._more};

  group('text content equals the source', () {
    for (final language in languages) {
      test(language.name, () {
        // A language that is added without a fixture takes the hostile text.
        final sample = samples[language.name] ?? _hostile;
        _expectText(language, sample);
        _expectText(language, sample.replaceAll('\n', '\r\n'));
        _expectText(language, sample.replaceAll('\n', '\r'));
        _expectText(language, '$sample$_hostile');
      });
    }

    test('for the edges of a text', () {
      for (final source in [
        '',
        '\n',
        '\r',
        '\r\n',
        '\r\r\n',
        'a',
        'a\n',
        'a\r',
        'a\r\n',
        '\na',
        '\r\n\r\n',
        '/*\r*/\r',
        '\u0000',
        '\uD800',
        '\uDC00x\uD800',
        _hostile,
      ]) {
        _expectText(dartLanguage, source, reason: jsonEncode(source));
      }
    });

    test('for random texts', () {
      const alphabet = [
        '<', '>', '&', '"', "'", '\n', '\r', 'a', 'x', ' ', '/', '*', //
        r'$', '{', '}', '#', '`', '=', 'é', '😀',
      ];
      final random = Random(7);
      final all = [dartLanguage, htmlLanguage, markdownLanguage, bashLanguage];
      for (var n = 0; n < 2000; n++) {
        final source = [
          for (var i = random.nextInt(60); i > 0; i--)
            alphabet[random.nextInt(alphabet.length)],
        ].join();
        final language = all[n % all.length];
        _expectText(language, source, reason: jsonEncode(source));
      }
    });
  });

  test('markup in a string makes no element', () {
    final html = renderHtml(dartLanguage.highlight('"</span><script>"'));
    expect(html, isNot(contains('<script')));
    expect(
      html,
      '<span class="glz-string">&quot;&lt;/span&gt;&lt;script&gt;&quot;</span>',
    );
  });

  const source =
      'final x = "<a&b>"; // \'c\'\r\n'
      '\r\n'
      '/* d\r\n'
      'e */ print(x);';

  test('golden with classes', () {
    expect(
      renderHtml(dartLanguage.highlight(source)),
      '<span class="glz-keyword">final</span> x '
      '<span class="glz-operator">=</span> '
      '<span class="glz-string">&quot;&lt;a&amp;b&gt;&quot;</span>'
      '<span class="glz-punctuation">;</span> '
      '<span class="glz-comment">// \'c\'</span>\n'
      '\n'
      '<span class="glz-comment">/* d</span>\n'
      '<span class="glz-comment">e */</span> '
      '<span class="glz-function">print</span>'
      '<span class="glz-punctuation">(</span>x'
      '<span class="glz-punctuation">);</span>',
    );
  });

  test('golden with inline styles', () {
    expect(
      renderHtml(dartLanguage.highlight(source), styles: _styles),
      '<span style="color:red">final</span> x = '
      '<span style="color:green">&quot;&lt;a&amp;b&gt;&quot;</span>; '
      '<span style="color:gray">// \'c\'</span>\n'
      '\n'
      '<span style="color:gray">/* d</span>\n'
      '<span style="color:gray">e */</span> print(x);',
    );
  });

  test('a style for plain text does not reach over other kinds', () {
    expect(
      renderHtml(dartLanguage.highlight('final x = 1;'), styles: _plainStyles),
      '<span style="color:red">final</span>'
      '<span style="color:blue"> x </span>='
      '<span style="color:blue"> </span>1;',
    );
  });

  test('text without a span is written in one piece', () {
    final sink = _Writes();
    writeHtml(sink, dartLanguage.highlight('a = b + 12;'), styles: _styles);
    expect(sink.writes, ['a = b + 12;']);
  });

  test('a run of one kind is one span, spaces are not bridged', () {
    expect(
      renderHtml(dartLanguage.highlight('final var')),
      '<span class="glz-keyword">final</span> '
      '<span class="glz-keyword">var</span>',
    );
  });

  group('lines', () {
    final h = dartLanguage.highlight('var a;\r\n/* b\r\nc */\r\nd\r');

    test('one line and a range', () {
      expect(
        renderHtml(h, startLine: 2, endLine: 3),
        '<span class="glz-comment">c */</span>',
      );
      expect(
        _undo(renderHtml(h, startLine: 1, endLine: 3)),
        '/* b\nc */',
      );
      expect(renderHtml(h, startLine: 4), '');
      expect(renderHtml(h, startLine: 2, endLine: 2), '');
    });

    test('the lines of a text make its whole output', () {
      for (final snapshot in [
        h,
        dartLanguage.highlightUtf8(utf8.encode(h.source)),
      ]) {
        final lines = [
          for (var i = 0; i < snapshot.lineCount; i++)
            renderHtml(snapshot, startLine: i, endLine: i + 1),
        ];
        // The CR that ends the text stays with the last line.
        expect(lines.last, 'd\n');
        expect(lines.join('\n'), renderHtml(snapshot));
      }
    });

    test('outside the text are refused', () {
      expect(() => renderHtml(h, startLine: -1), throwsRangeError);
      expect(() => renderHtml(h, startLine: 5), throwsRangeError);
      expect(() => renderHtml(h, endLine: 5), throwsRangeError);
      expect(
        () => renderHtml(h, startLine: 3, endLine: 2),
        throwsRangeError,
      );
    });
  });

  test('ASCII bytes give the same output and stay bytes', () {
    for (final sample in samples.values) {
      for (final text in [
        sample,
        sample.replaceAll('\n', '\r\n'),
        '$sample\r',
      ]) {
        if (text.codeUnits.any((u) => u > 0x7F)) {
          continue;
        }
        final bytes = dartLanguage.highlightUtf8(utf8.encode(text));
        expect(bytes.isAsciiBytesBacked, isTrue);
        final string = dartLanguage.highlight(text);
        expect(renderHtml(bytes), renderHtml(string));
        expect(
          renderHtml(bytes, startLine: bytes.lineCount ~/ 2),
          renderHtml(string, startLine: string.lineCount ~/ 2),
        );
        expect(bytes.isAsciiBytesBacked, isTrue);
      }
    }
  });

  test('no write ends inside a surrogate pair', () {
    const language = Language(name: 'units', lexer: _UnitLexer());
    const text = '😀a😀😀\n<😀>';
    final h = language.highlight(text);
    for (final styles in [null, _styles, _plainStyles]) {
      final sink = _Writes();
      writeHtml(sink, h, styles: styles);
      for (final write in sink.writes) {
        expect(utf8.decode(utf8.encode(write)), write);
      }
      expect(_undo(sink.writes.join()), text);
    }
  });

  group('what the caller gives', () {
    final h = dartLanguage.highlight('final x = 1;');

    test('cannot leave the class attribute', () {
      for (final prefix in [
        '"><script>alert(1)</script>',
        'a"b',
        'a b',
        'a&quot;',
        'a>',
        'a\n',
        'a.b',
        '-a',
        '1a',
        'é',
      ]) {
        expect(
          () => renderHtml(h, classPrefix: prefix),
          throwsArgumentError,
          reason: prefix,
        );
        expect(() => checkHtmlClassPrefix(prefix), throwsArgumentError);
      }
      for (final prefix in ['', 'a', '_', 'hl-', 'My_2-']) {
        expect(
          renderHtml(h, classPrefix: prefix),
          startsWith('<span class="${prefix}keyword">final</span>'),
        );
      }
    });

    test('cannot leave the style attribute', () {
      const hostile = 'a"><script>alert(1)</script>&';
      final html = renderHtml(
        h,
        styles: TokenTable<String>(hostile),
      );
      expect(html, isNot(contains('<script')));
      expect(
        html,
        startsWith(
          '<span style="a&quot;&gt;&lt;script&gt;alert(1)'
          '&lt;/script&gt;&amp;">final</span>',
        ),
      );
      expect(_undo(html), 'final x = 1;');
    });
  });
}
