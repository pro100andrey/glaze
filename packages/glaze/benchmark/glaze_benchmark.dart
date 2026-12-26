/// AOT throughput benchmark for `glaze` over realistic 12,000-line workloads.
library;

import 'dart:convert';
import 'dart:io';

import 'package:glaze/glaze.dart';
import 'package:glaze/html.dart';

import 'corpus.dart';

const _targetLines = 12000;
const _warmupRuns = 3;
const _timedRuns = 7;
const _minLinesPerMs = 2000.0;

/// For rows that only watch for quadratic time, which is slower by far more.
const _minGuardLinesPerMs = 1000.0;

/// HTML is several times the source, and its pieces cost more than lexing.
const _minHtmlLinesPerMs = 150.0;

final class _RunAcc {
  var value = 0;
}

void _onVisitRun(_RunAcc acc, int start, int end, TokenKind kind) {
  acc.value += end - start + kind.index;
}

double _median(List<double> values) {
  values.sort();
  return values[values.length ~/ 2];
}

final class _Row {
  const _Row(
    this.name,
    this.linesPerMs,
    this.mbPerSec,
    this.checksum, {
    required this.minLinesPerMs,
  });

  final String name;
  final double linesPerMs;
  final double mbPerSec;
  final int checksum;
  final double minLinesPerMs;
}

_Row _measure(
  String name,
  int lines,
  int bytes,
  int Function() run, {
  double minLinesPerMs = _minLinesPerMs,
}) {
  var sink = 0;
  for (var i = 0; i < _warmupRuns; i++) {
    sink ^= run();
  }
  final rates = <double>[];
  final sw = Stopwatch();
  for (var i = 0; i < _timedRuns; i++) {
    sw
      ..reset()
      ..start();
    sink ^= run();
    sw.stop();
    final ms = sw.elapsedMicroseconds / 1000.0;
    rates.add(lines / ms);
  }
  final medLinesPerMs = _median(rates);
  final mbPerSec = (bytes / (1024 * 1024)) * (medLinesPerMs / lines) * 1000.0;
  return _Row(
    name,
    medLinesPerMs,
    mbPerSec,
    sink,
    minLinesPerMs: minLinesPerMs,
  );
}

void main() {
  final dartText = repeatToLines(dartChunk, _targetLines);
  final dartBytes = utf8.encode(dartText);
  final tsText = repeatToLines(tsChunk, _targetLines);
  final tsBytes = utf8.encode(tsText);
  final pyText = repeatToLines(pyChunk, _targetLines);
  final pyBytes = utf8.encode(pyText);
  final rustText = repeatToLines(rustChunk, _targetLines);
  final rustBytes = utf8.encode(rustText);
  final jsonText = repeatToLines(jsonChunk, _targetLines);
  final jsonBytes = utf8.encode(jsonText);
  final htmlText = repeatToLines(htmlChunk, _targetLines);
  final htmlBytes = utf8.encode(htmlText);
  final mdText = repeatToLines(mdChunk, _targetLines);
  final graphqlText = repeatToLines(graphqlChunk, _targetLines);
  final makeText = repeatToLines(makeChunk, _targetLines);
  final solidityText = repeatToLines(solidityChunk, _targetLines);
  final juliaText = repeatToLines(juliaChunk, _targetLines);
  final clojureText = repeatToLines(clojureChunk, _targetLines);
  final erlangText = repeatToLines(erlangChunk, _targetLines);
  final latexText = repeatToLines(latexChunk, _targetLines);
  final nginxText = repeatToLines(nginxChunk, _targetLines);
  final batchText = repeatToLines(batchChunk, _targetLines);
  final mermaidText = repeatToLines(mermaidChunk, _targetLines);
  final typstText = repeatToLines(typstChunk, _targetLines);
  final csvText = repeatToLines(csvChunk, _targetLines);
  final jinjaText = repeatToLines(jinjaChunk, _targetLines);
  // No `*/` is left, so every line stays inside the comment.
  final unclosedText = '/*\n${dartText.replaceAll('*/', '* ')}';

  final dartDoc = SourceDocument.fromString(dartText);
  final dartUtf8Doc = SourceDocument.fromUtf8(dartBytes);
  final tsUtf8Doc = SourceDocument.fromUtf8(tsBytes);
  final pyUtf8Doc = SourceDocument.fromUtf8(pyBytes);
  final rustUtf8Doc = SourceDocument.fromUtf8(rustBytes);
  final jsonUtf8Doc = SourceDocument.fromUtf8(jsonBytes);
  final htmlUtf8Doc = SourceDocument.fromUtf8(htmlBytes);
  final editableDoc = EditableSourceDocument(dartText);
  final editableH = Highlighter(dartLanguage, editableDoc)..catchUp(1000);
  final scrollH = Highlighter(dartLanguage, dartDoc)..catchUp(1000);

  // Pre-warm viewport cache for steady-state scroll measurement.
  for (var line = 0; line < 120; line++) {
    scrollH.lineTokenCount(line);
  }
  for (var line = 0; line < 60; line++) {
    editableH.lineTokenCount(line);
  }
  var editFlip = false;
  final runAcc = _RunAcc();
  final dartSnapshot = dartLanguage.highlight(dartText);

  final rows = <_Row>[
    _measure(
      'dart batch highlight (String)',
      _targetLines,
      dartBytes.length,
      () => dartLanguage.highlight(dartText).runCount,
    ),
    _measure(
      'dart batch highlightUtf8 (ASCII)',
      _targetLines,
      dartBytes.length,
      () {
        final snap = dartLanguage.highlightUtf8(dartBytes);
        if (!snap.isAsciiBytesBacked) {
          throw StateError('expected zero-string ASCII backing');
        }
        return snap.runCount;
      },
    ),
    _measure(
      'ts/jsx batch highlight',
      _targetLines,
      tsText.length,
      () => typescriptLanguage.highlight(tsText).runCount,
    ),
    _measure(
      'json batch highlight',
      _targetLines,
      jsonText.length,
      () => jsonLanguage.highlight(jsonText).runCount,
    ),
    _measure(
      'html batch highlight',
      _targetLines,
      htmlText.length,
      () => htmlLanguage.highlight(htmlText).runCount,
    ),
    _measure(
      'markdown+fences batch highlight',
      _targetLines,
      mdText.length,
      () => markdownLanguage.highlight(mdText).runCount,
    ),
    // An unclosed comment and languages that search every line for a marker:
    // quadratic if a search ever leaves its line.
    _measure(
      'unclosed /* over dart batch highlight',
      _targetLines,
      unclosedText.length,
      () => cssLanguage.highlight(unclosedText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'graphql batch highlight',
      _targetLines,
      graphqlText.length,
      () => graphqlLanguage.highlight(graphqlText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'makefile batch highlight',
      _targetLines,
      makeText.length,
      () => makefileLanguage.highlight(makeText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'solidity batch highlight',
      _targetLines,
      solidityText.length,
      () => solidityLanguage.highlight(solidityText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'julia batch highlight',
      _targetLines,
      juliaText.length,
      () => juliaLanguage.highlight(juliaText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'clojure batch highlight',
      _targetLines,
      clojureText.length,
      () => clojureLanguage.highlight(clojureText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'erlang batch highlight',
      _targetLines,
      erlangText.length,
      () => erlangLanguage.highlight(erlangText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'latex batch highlight',
      _targetLines,
      latexText.length,
      () => latexLanguage.highlight(latexText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'nginx batch highlight',
      _targetLines,
      nginxText.length,
      () => nginxLanguage.highlight(nginxText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'batch (.bat) highlight',
      _targetLines,
      batchText.length,
      () => batchLanguage.highlight(batchText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'mermaid batch highlight',
      _targetLines,
      mermaidText.length,
      () => mermaidLanguage.highlight(mermaidText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'typst batch highlight',
      _targetLines,
      typstText.length,
      () => typstLanguage.highlight(typstText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'csv batch highlight',
      _targetLines,
      csvText.length,
      () => csvLanguage.highlight(csvText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'jinja batch highlight',
      _targetLines,
      jinjaText.length,
      () => jinjaLanguage.highlight(jinjaText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    // A data lexer, over the text of the first row.
    _measure(
      'generic (dart text) batch highlight',
      _targetLines,
      dartBytes.length,
      () => genericLanguage.highlight(dartText).runCount,
      minLinesPerMs: _minGuardLinesPerMs,
    ),
    _measure(
      'dart catchUp skipLine (ASCII UTF-8)',
      _targetLines,
      dartBytes.length,
      () {
        final h = Highlighter(dartLanguage, dartUtf8Doc)..catchUp(1000);
        return h.isCaughtUp ? 1 : 0;
      },
    ),
    _measure(
      'ts/jsx catchUp skipLine (ASCII UTF-8)',
      _targetLines,
      tsBytes.length,
      () {
        final h = Highlighter(typescriptLanguage, tsUtf8Doc)..catchUp(1000);
        return h.isCaughtUp ? 1 : 0;
      },
    ),
    _measure(
      'python catchUp skipLine (ASCII UTF-8)',
      _targetLines,
      pyBytes.length,
      () {
        final h = Highlighter(pythonLanguage, pyUtf8Doc)..catchUp(1000);
        return h.isCaughtUp ? 1 : 0;
      },
    ),
    _measure(
      'rust catchUp skipLine (ASCII UTF-8)',
      _targetLines,
      rustBytes.length,
      () {
        final h = Highlighter(rustLanguage, rustUtf8Doc)..catchUp(1000);
        return h.isCaughtUp ? 1 : 0;
      },
    ),
    _measure(
      'json catchUp skipLine (ASCII UTF-8)',
      _targetLines,
      jsonBytes.length,
      () {
        final h = Highlighter(jsonLanguage, jsonUtf8Doc)..catchUp(1000);
        return h.isCaughtUp ? 1 : 0;
      },
    ),
    _measure(
      'html catchUp skipLine (ASCII UTF-8)',
      _targetLines,
      htmlBytes.length,
      () {
        final h = Highlighter(htmlLanguage, htmlUtf8Doc)..catchUp(1000);
        return h.isCaughtUp ? 1 : 0;
      },
    ),
    _measure(
      'dart renderHtml (classes)',
      _targetLines,
      dartBytes.length,
      () => renderHtml(dartSnapshot).length,
      minLinesPerMs: _minHtmlLinesPerMs,
    ),
    _measure(
      'dart Highlighter scroll (60-line window)',
      _targetLines,
      dartBytes.length,
      () {
        var total = 0;
        for (var top = 0; top < 200; top++) {
          for (var r = 0; r < 60; r++) {
            total += scrollH.lineTokenCount(top + r);
          }
        }
        return total;
      },
    ),
    _measure(
      'dart visitLineRuns [20..100) horiz clip',
      _targetLines,
      dartBytes.length,
      () {
        runAcc.value = 0;
        for (var top = 0; top < 200; top++) {
          for (var r = 0; r < 60; r++) {
            scrollH.visitLineRuns(
              top + r,
              runAcc,
              _onVisitRun,
              startCol: 20,
              endCol: 100,
            );
          }
        }
        return runAcc.value;
      },
    ),
    _measure(
      'dart Editable edit + 60-line viewport',
      60,
      dartBytes.length ~/ 200,
      () {
        runAcc.value = 0;
        editFlip = !editFlip;
        editableDoc.replaceRange(0, 1, editFlip ? ' ' : '/');
        for (var line = 0; line < 60; line++) {
          editableH.visitLineRuns(line, runAcc, _onVisitRun);
        }
        return runAcc.value;
      },
    ),
  ];

  stdout
    ..writeln(
      'glaze AOT throughput benchmark ($_targetLines lines, '
      'median of $_timedRuns runs)',
    )
    ..writeln('─' * 72);
  for (final row in rows) {
    final name = row.name.padRight(42);
    final lms = row.linesPerMs.toStringAsFixed(0).padLeft(7);
    final mbs = row.mbPerSec.toStringAsFixed(1).padLeft(7);
    stdout.writeln('$name $lms lines/ms  $mbs MB/s');
  }
  stdout
    ..writeln('─' * 72)
    ..writeln(
      'UTF-8 linesMade=${dartUtf8Doc.linesMade} '
      'scroll linesSliced=${scrollH.linesSliced}',
    );

  if (dartUtf8Doc.linesMade != 0) {
    throw StateError('expected zero line strings from ASCII UTF-8 catchUp');
  }
  if (scrollH.linesSliced != 0) {
    throw StateError('expected zero sliced strings during Dart scroll');
  }
  for (final row in rows) {
    if (row.linesPerMs < row.minLinesPerMs) {
      throw StateError(
        '${row.name} measured ${row.linesPerMs.toStringAsFixed(0)} lines/ms '
        '(< ${row.minLinesPerMs.toStringAsFixed(0)} threshold)',
      );
    }
  }
  editableH.dispose();
}
