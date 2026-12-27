import 'dart:convert';

import 'package:glaze/ansi.dart';
import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:test/test.dart';

String _stripAnsi(String input) {
  final out = StringBuffer();
  var i = 0;
  while (i < input.length) {
    if (input.codeUnitAt(i) == 0x1B &&
        i + 1 < input.length &&
        input.codeUnitAt(i + 1) == 0x5B) {
      final m = input.indexOf('m', i + 2);
      if (m >= 0) {
        i = m + 1;
        continue;
      }
    }
    out.writeCharCode(input.codeUnitAt(i));
    i++;
  }
  return out.toString();
}

String _lineFeeds(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

final class _UnitLexer implements Lexer {
  const _UnitLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var kw = true;
    for (var end = 1; end <= s.length; end++) {
      s.emit(kw ? TokenKind.keyword : TokenKind.string, end);
      kw = !kw;
    }
    return state;
  }

  @override
  StateId skipLine(TokenScanner s, StateId state) => state;
}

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

void main() {
  test('round-trips source text across all 79 languages and hostile input', () {
    const hostile = 'final s = "a\uD83D\uDE00b";\r\n// c\r\nx = 1;\r';
    for (final language in languages) {
      final snap = language.highlight(hostile);
      expect(
        _stripAnsi(renderAnsi(snap)),
        _lineFeeds(hostile),
        reason: language.name,
      );
      expect(
        _stripAnsi(renderAnsi(snap, styles: defaultAnsiLightStyles)),
        _lineFeeds(hostile),
        reason: '${language.name} light',
      );
    }
  });

  test('closes every SGR span before line break and validates slices', () {
    final snap = dartLanguage.highlight('/* a\nb\nc */');
    final lines = renderAnsi(snap, endLine: 2).split('\n');
    expect(lines, hasLength(2));
    for (final line in lines) {
      expect(line, endsWith('\x1B[0m'));
    }
  });

  test('preserves ASCII UTF-8 backing without decoding full snapshot', () {
    final snap = dartLanguage.highlightUtf8(
      utf8.encode('final a = 1;\nfinal b = 2;\n'),
    );
    expect(snap.isAsciiBytesBacked, isTrue);
    final out = renderAnsi(snap, startLine: 1, endLine: 2);
    expect(_stripAnsi(out), 'final b = 2;');
    expect(snap.isAsciiBytesBacked, isTrue);
  });

  test('never splits surrogate pairs across sink writes', () {
    const emoji = Language(name: 'emoji', lexer: _UnitLexer());
    final sink = _Writes();
    writeAnsi(sink, emoji.highlight('a😀b'));
    for (final chunk in sink.writes) {
      if (chunk.isNotEmpty) {
        final last = chunk.codeUnitAt(chunk.length - 1);
        expect(last >= 0xD800 && last < 0xDC00, isFalse);
      }
    }
    expect(_stripAnsi(sink.writes.join()), 'a😀b');
  });

  test('SGR builders and checkAnsiSgr guard against injection', () {
    expect(ansiSgr(foreground: 35, bold: true), '1;35');
    expect(ansi256(foreground: 208, background: 235), '38;5;208;48;5;235');
    expect(
      ansiRgb(foreground: 0xFF8800, italic: true, underline: true),
      '3;4;38;2;255;136;0',
    );
    expect(ansiRgb(strikethrough: true), '9');
    expect(() => checkAnsiSgr(''), returnsNormally);
    expect(() => checkAnsiSgr('1;38;2;1;2;3'), returnsNormally);
    for (final bad in ['31;', ';31', '31;;32', '31m', '\x1B[31', '31a']) {
      expect(() => checkAnsiSgr(bad), throwsArgumentError, reason: bad);
    }
  });

  test('neutralizes terminal control codes from source text by default', () {
    const hostile = 'a\x1B[2J\x1B]52;c;evil\x07\u009B31m\x00\x08\x7Fb';
    final snap = Language.plain.highlight(hostile);
    final safe = renderAnsi(snap);
    expect(safe.contains('\x1B'), isFalse);
    expect(safe.contains('\x07'), isFalse);
    expect(safe.contains('\u009B'), isFalse);
    expect(safe.contains('\x00'), isFalse);
    expect(safe.contains('\x08'), isFalse);
    expect(safe.contains('\x7F'), isFalse);
    expect(
      safe,
      'a\u241B[2J\u241B]52;c;evil\u2407\uFFFD31m\u2400\u2408\u2421b',
    );

    final raw = renderAnsi(snap, escapeControls: false);
    expect(raw, hostile);
  });

  test('a lone CR inside a token does not leave its style open', () {
    final out = renderAnsi(cLanguage.highlight('/*a\rb\r*/ x\r\ny'));
    final lines = out.split('\n');
    expect(lines, hasLength(4));
    for (final line in lines) {
      expect('\x1B['.allMatches(line).length.isEven, isTrue, reason: line);
      expect(line.contains('\x1B['), line.endsWith('m') || line.contains('m '));
    }
    expect(
      renderAnsi(cLanguage.highlight('// a\rb')),
      matches('^\x1B\\[[0-9;]+m// a\x1B\\[0m\n\x1B\\[[0-9;]+mb\x1B\\[0m\$'),
    );
  });
}
