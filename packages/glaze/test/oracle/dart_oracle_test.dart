/// Character-by-character comparison of [dartLanguage] against the Dart SDK's
/// own `_fe_analyzer_shared` scanner on every `.dart` file in this repository
/// plus a synthetic torture fixture.
@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:_fe_analyzer_shared/src/scanner/scanner.dart' as fe;
import 'package:_fe_analyzer_shared/src/scanner/token.dart' as fe;
import 'package:glaze/glaze.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _other = 0;
const _comment = 1;
const _string = 2;
const _number = 3;
const _keyword = 4;

const _names = ['other', 'comment', 'string', 'number', 'keyword'];

typedef _Span = ({int want, int got, String text, String line, int column});
typedef _Known = ({String why, bool Function(_Span) matches});

const _soft = {
  'abstract', 'as', 'async', 'await', 'base', 'covariant', 'deferred',
  'dynamic', 'enum', 'export', 'extension', 'external', 'factory', 'Function',
  'get', 'hide', 'implements', 'import', 'inline', 'interface', 'late',
  'library', 'mixin', 'native', 'of', 'on', 'operator', 'out', 'part', 'patch',
  'required', 'sealed', 'set', 'show', 'source', 'static', 'super', 'sync',
  'type', 'typedef', 'void', 'when', 'yield', //
};

final List<_Known> _known = [
  (
    why: 'symbol literals #name are constant tokens in glaze',
    matches: (s) => s.want == _other && s.got == _keyword && s.text[0] == '#',
  ),
  (
    why: 'contextual/built-in identifiers are distinguished by position',
    matches: (s) =>
        s.want == _keyword && s.got == _other && _soft.contains(s.text),
  ),
  (
    why: '#! shebang script tags are highlighted as comments by glaze',
    matches: (s) =>
        s.want == _other &&
        s.got == _comment &&
        s.column == 0 &&
        s.text.startsWith('#!'),
  ),
  (
    why: '.new constructor tear-offs are treated as member names',
    matches: (s) =>
        s.want == _keyword &&
        s.got == _other &&
        s.text == 'new' &&
        s.line.substring(0, s.column).endsWith('.'),
  ),
];

final String _torture = [
  '#!/usr/bin/env dart',
  '/// Triple slash doc comment',
  '//// Regular quadruple slash comment',
  '/** Block doc /* nested */ still doc */',
  '/* Plain block /* nested /* deep */ */ */',
  'abstract final class Demo {',
  '  static const sym = #my_symbol;',
  '  static const ctor = Demo.new;',
  '  final int dec = 1_000_000;',
  '  final int hex = 0xFF_AA_01;',
  '  final double sci = 1.5e-3;',
  '  final String raw = r"""raw \$notVar \\n \'\'\' """;',
  '  final String s = "a \${\'b \${dec + 1}\'} \\x41 \\u{1F600} \$sym";',
  "  final String multi = '''",
  r'line 1 ${hex}',
  'line 2',
  "''';",
  '  int get value => dec;',
  '  int show() => 0;',
  '}',
  '',
].join('\n');

Uint8List _oracle(String source) {
  final cats = Uint8List(source.length);
  void mark(int from, int to, int cat) => cats.fillRange(from, to, cat);

  fe.Token? t = fe.scanString(source, includeComments: true).tokens;
  while (t != null) {
    fe.Token? c = t.precedingComments;
    while (c != null) {
      mark(c.offset, c.end, _comment);
      c = c.next;
    }
    if (t.isEof) {
      break;
    }
    final type = t.type;
    if (type == fe.TokenType.STRING) {
      mark(t.offset, t.end, _string);
    } else if (type == fe.TokenType.INT ||
        type == fe.TokenType.INT_WITH_SEPARATORS ||
        type == fe.TokenType.DOUBLE ||
        type == fe.TokenType.DOUBLE_WITH_SEPARATORS ||
        type == fe.TokenType.HEXADECIMAL ||
        type == fe.TokenType.HEXADECIMAL_WITH_SEPARATORS) {
      mark(t.offset, t.end, _number);
    } else if (t.isKeyword &&
        t.previous?.type != fe.TokenType.STRING_INTERPOLATION_IDENTIFIER) {
      mark(t.offset, t.end, _keyword);
    }
    t = t.next;
  }
  return cats;
}

Uint8List _ours(String source) {
  final cats = Uint8List(source.length);
  final snap = dartLanguage.highlight(source);
  for (var line = 0; line < snap.lineCount; line++) {
    final base = snap.lineStart(line);
    snap.forEachRun(line, (start, end, kind) {
      final cat = switch (kind) {
        TokenKind.comment || TokenKind.docComment => _comment,
        TokenKind.string || TokenKind.escape => _string,
        TokenKind.number => _number,
        TokenKind.keyword || TokenKind.constant => _keyword,
        _ => _other,
      };
      cats.fillRange(base + start, base + end, cat);
    });
  }
  return cats;
}

Iterable<(int, _Span)> _spans(String source) sync* {
  final want = _oracle(source);
  final got = _ours(source);
  var i = 0;
  var start = 0;
  while (i < source.length) {
    final c = source.codeUnitAt(i);
    if (c == 0x0A) {
      start = i + 1;
    }
    if (c == 0x0A ||
        c == 0x0D ||
        want[i] == got[i] ||
        i - start >= maxTokenizedLineLength) {
      i++;
      continue;
    }
    var j = i + 1;
    while (j < source.length &&
        source.codeUnitAt(j) != 0x0A &&
        source.codeUnitAt(j) != 0x0D &&
        want[j] == want[i] &&
        got[j] == got[i]) {
      j++;
    }
    final lineStart = source.lastIndexOf('\n', i) + 1;
    final lineEnd = source.indexOf('\n', i);
    yield (
      i,
      (
        want: want[i],
        got: got[i],
        text: source.substring(i, j),
        column: i - lineStart,
        line: source.substring(
          lineStart,
          lineEnd < 0 ? source.length : lineEnd,
        ),
      ),
    );
    i = j;
  }
}

List<String> _unknownDisagreements(String label, String source) {
  final out = <String>[];
  for (final (offset, span) in _spans(source)) {
    if (_known.any((k) => k.matches(span))) {
      continue;
    }
    final line = '\n'.allMatches(source.substring(0, offset)).length + 1;
    out.add(
      '$label:$line: scanner says ${_names[span.want]}, '
      'lexer says ${_names[span.got]} for `${span.text}`\n  ${span.line}',
    );
  }
  return out;
}

List<String> _repoDartFiles() {
  final files = <String>[];
  final base = Directory('lib').existsSync() ? '.' : 'packages/glaze';
  for (final dirName in ['lib', 'test', 'tool', 'benchmark']) {
    final dir = Directory(p.join(base, dirName));
    if (!dir.existsSync()) {
      continue;
    }
    for (final entity in dir.listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        files.add(entity.path);
      }
    }
  }
  files.sort();
  return files;
}

void main() {
  final files = _repoDartFiles();

  test('scans repository Dart files with _fe_analyzer_shared oracle', () {
    expect(files.length, greaterThanOrEqualTo(20));
    final wrong = <String>[];
    for (final file in files) {
      wrong.addAll(
        _unknownDisagreements(
          p.relative(file),
          File(file).readAsStringSync(),
        ),
      );
    }
    expect(wrong, isEmpty, reason: wrong.take(20).join('\n'));
  });

  test('matches SDK scanner on synthetic Dart torture fixture', () {
    final wrong = _unknownDisagreements('torture.dart', _torture);
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('all known disagreement entries remain active', () {
    final seen = List.filled(_known.length, 0);
    for (final (_, span) in _spans(_torture)) {
      for (var k = 0; k < _known.length; k++) {
        if (_known[k].matches(span)) {
          seen[k]++;
        }
      }
    }
    expect(seen, everyElement(greaterThan(0)), reason: '$seen');
  });
}
