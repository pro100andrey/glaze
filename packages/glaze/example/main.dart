/// Minimal example showing batch snapshots, zero-closure horizontal clipping,
/// live incremental editing, `TokenTable` lookup, language detection, HTML
/// output, and a language described by data in `glaze`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:glaze/detect.dart';
import 'package:glaze/glaze.dart';
import 'package:glaze/html.dart';
import 'package:glaze/lexer.dart';

final _ansiColors = TokenTable<String>(
  '',
  const {
    TokenKind.keyword: '35',
    TokenKind.type: '36',
    TokenKind.string: '32',
    TokenKind.number: '33',
    TokenKind.comment: '90',
    TokenKind.docComment: '90',
  },
);

final class _RunPrinter {
  _RunPrinter(this.line);

  String line;
  final out = StringBuffer();
}

void _printSpan(_RunPrinter state, int start, int end, TokenKind kind) {
  final code = _ansiColors[kind];
  final slice = state.line.substring(start, end);
  if (code.isEmpty) {
    state.out.write(slice);
  } else {
    state.out.write('\x1B[${code}m$slice\x1B[0m');
  }
}

final Language _demoLanguage = DataLexer(
  words: {
    TokenKind.keyword: ['let', 'show'],
  },
  lineComments: ['--'],
  strings: [const StringDelimiter("'")],
).toLanguage(name: 'demo', extensions: ['demo']);

void main() {
  const sample = '''
/// Greets a developer.
final greeting = 'hello glaze';
final count = 55;
''';

  // 1. Zero-string pure-ASCII UTF-8 batch snapshot.
  final snapshot = dartLanguage.highlightUtf8(utf8.encode(sample));
  stdout.writeln(
    'Snapshot: ${snapshot.lineCount} lines, ${snapshot.runCount} runs, '
    'asciiBacked=${snapshot.isAsciiBytesBacked}',
  );

  // 2. Zero-closure rendering with horizontal column clipping.
  final printer = _RunPrinter(snapshot.lineText(1));
  snapshot.visitLineRuns(
    1,
    printer,
    _printSpan,
    includePlain: true,
  );
  stdout.writeln(printer.out);

  // 3. Live editing with O(1) edit convergence.
  final editable = EditableSourceDocument(sample);
  final live = Highlighter(dartLanguage, editable)..catchUp(100);
  editable.replaceRange(
    editable.lineStart(2) + 14,
    editable.lineStart(2) + 16,
    '56',
  );
  stdout.writeln(
    'After edit: line 2 tokens=${live.lineTokenCount(2)}, '
    'isCaughtUp=${live.isCaughtUp}',
  );
  live.dispose();

  // 4. The language of a text without a name, or `null` when unsure.
  final found = detectLanguage('SELECT name FROM users WHERE id = 1;');
  // 5. HTML with a class for each token kind.
  stdout
    ..writeln('Detected: ${found?.language.name}')
    ..writeln(renderHtml(snapshot, endLine: 2));

  // 6. A language described by data.
  final demo = _demoLanguage.highlight("let x = 'hi' -- greet");
  stdout.writeln(demo.runsOf(0).map((run) => run.kind.name).join(' '));
}
