/// AOT throughput benchmark for `glaze` over realistic 12,000-line workloads.
library;

import 'dart:convert';
import 'dart:io';

import 'package:glaze/glaze.dart';

const _targetLines = 12000;
const _warmupRuns = 3;
const _timedRuns = 7;
const _minLinesPerMs = 2000.0;

/// For rows that only watch for quadratic time, which is slower by far more.
const _minGuardLinesPerMs = 1000.0;

final class _RunAcc {
  var value = 0;
}

void _onVisitRun(_RunAcc acc, int start, int end, TokenKind kind) {
  acc.value += end - start + kind.index;
}

const _graphqlChunk = '''
type Item implements Node {
  id: ID!
  title: String @deprecated(reason: "no")
  tags(first: Int = 10): [String!]!
}

''';

const _makeChunk = r'''
build/%.o: src/%.c | build
	$(CC) $(CFLAGS) -c $< -o $@

FLAGS := -O2 -Wall
''';

String _repeatToLines(String chunk, int lines) {
  final chunkLines = '\n'.allMatches(chunk).length;
  final repeats = (lines + chunkLines - 1) ~/ chunkLines;
  final buf = StringBuffer();
  for (var i = 0; i < repeats; i++) {
    buf.write(chunk);
  }
  final all = buf.toString().split('\n');
  return all.take(lines).join('\n');
}

const _dartChunk = r'''
/// Computes a rolling hash over [data] with zero allocations.
final class DemoService {
  /// Creates a service with [limit].
  const DemoService(this.limit);

  /// Maximum entries retained.
  final int limit;

  int compute(List<int> data) {
    var acc = 0;
    for (var i = 0; i < data.length; i++) {
      final value = data[i] + 1_000;
      acc = (acc * 31 + value) & 0x3FFFFFFF;
    }
    return acc;
  }

  String describe(String name) => 'service=$name limit=${limit * 2}';
}
''';

const _tsChunk = r'''
/** Formats a user badge for the UI. */
export interface UserBadgeProps {
  readonly id: number;
  readonly label: string;
}

export const UserBadge = ({ id, label }: UserBadgeProps) => {
  const slug = label.replace(/[\s_]+/g, '-');
  return <div data-id={id} className="badge">{`${slug}:${id}`}</div>;
};
''';

const _jsonChunk = r'''
{
  "name": "glaze-package",
  "version": "1.0.0",
  "metrics": {"lines": 12000, "ratio": 0.985, "hex": 0xFF},
  "flags": [true, false, null, "escaped\nvalue\u0041"]
}
''';

const _mdChunk = '''
# Section Header

Some **bold** and *italic* prose with `inline code` and <https://example.com>.

```dart
final x = 42;
/// Embedded Dart doc comment
int add(int a, int b) => a + b;
```

```json
{"ok": true, "count": 123}
```
''';

const _pyChunk = '''
from dataclasses import dataclass

@dataclass
class UserRecord:
    """Represents a user record."""
    user_id: int
    name: str

def format_user(record: UserRecord, active: bool = True) -> str:
    tag = "on" if active else "off"
    return f"{record.user_id}:{record.name}:{tag}"
''';

const _rustChunk = '''
/// Computes the next hash bucket for `key`.
pub fn hash_bucket(key: u64, capacity: usize) -> usize {
    let mixed = key.wrapping_mul(0x9E37_79B9_7F4A_7C15);
    (mixed as usize) % capacity.max(1)
}

pub struct Bucket<T> {
    pub items: Vec<T>,
}
''';

const _htmlChunk = '''
<section class="card" data-id="42">
  <h2 class="title">Summary</h2>
  <p>Render <a href="https://example.com" class="link">fast code</a> cleanly.</p>
  <div class="badge" data-state="ok">ready</div>
</section>
''';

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
  final dartText = _repeatToLines(_dartChunk, _targetLines);
  final dartBytes = utf8.encode(dartText);
  final tsText = _repeatToLines(_tsChunk, _targetLines);
  final tsBytes = utf8.encode(tsText);
  final pyText = _repeatToLines(_pyChunk, _targetLines);
  final pyBytes = utf8.encode(pyText);
  final rustText = _repeatToLines(_rustChunk, _targetLines);
  final rustBytes = utf8.encode(rustText);
  final jsonText = _repeatToLines(_jsonChunk, _targetLines);
  final jsonBytes = utf8.encode(jsonText);
  final htmlText = _repeatToLines(_htmlChunk, _targetLines);
  final htmlBytes = utf8.encode(htmlText);
  final mdText = _repeatToLines(_mdChunk, _targetLines);
  final graphqlText = _repeatToLines(_graphqlChunk, _targetLines);
  final makeText = _repeatToLines(_makeChunk, _targetLines);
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
