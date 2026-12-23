/// The program that `xtask compare` builds against two versions of `glaze`.
///
/// Uses only API that 0.1.0 has. `list` prints the case names;
/// `<case> <iterations>` runs one case that many times, for `perf stat` to
/// count its instructions.
library;

import 'dart:convert';
import 'dart:io';

import 'package:glaze/glaze.dart';

import 'corpus.dart';

const _lines = 12000;

final _languages = <String, (Language, String)>{
  'dart': (dartLanguage, dartChunk),
  'typescript': (typescriptLanguage, tsChunk),
  'python': (pythonLanguage, pyChunk),
  'rust': (rustLanguage, rustChunk),
  'json': (jsonLanguage, jsonChunk),
  'html': (htmlLanguage, htmlChunk),
  'markdown': (markdownLanguage, mdChunk),
  'css': (cssLanguage, cssChunk),
  'graphql': (graphqlLanguage, graphqlChunk),
  'makefile': (makefileLanguage, makeChunk),
};

// An unclosed comment: no `*/` is left, so every line stays inside it.
const _unclosed = 'css-unclosed';

List<String> get _cases => [
  for (final name in _languages.keys) ...['$name highlight', '$name skipLine'],
  '$_unclosed highlight',
  '$_unclosed skipLine',
  'dart highlightUtf8',
];

int Function() _prepare(String name) {
  final [language, mode] = name.split(' ');
  final (Language lexer, String text) = language == _unclosed
      ? (
          cssLanguage,
          '/*\n${repeatToLines(dartChunk, _lines).replaceAll('*/', '* ')}',
        )
      : (
          _languages[language]!.$1,
          repeatToLines(_languages[language]!.$2, _lines),
        );
  switch (mode) {
    case 'highlight':
      return () => lexer.highlight(text).runCount;
    case 'highlightUtf8':
      final bytes = utf8.encode(text);
      return () => lexer.highlightUtf8(bytes).runCount;
    case 'skipLine':
      final document = SourceDocument.fromUtf8(utf8.encode(text));
      return () {
        final highlighter = Highlighter(lexer, document);
        var steps = 1;
        while (!highlighter.catchUp(1000)) {
          steps++;
        }
        return steps;
      };
    default:
      throw ArgumentError.value(name, 'case');
  }
}

/// Lists the cases, or runs one of them.
void main(List<String> args) {
  if (args case ['list']) {
    stdout.writeln(_cases.join('\n'));
    return;
  }
  final run = _prepare(args[0]);
  final iterations = int.parse(args[1]);
  var sink = 0;
  for (var i = 0; i < iterations; i++) {
    sink ^= run();
  }
  stdout.writeln(sink);
}
