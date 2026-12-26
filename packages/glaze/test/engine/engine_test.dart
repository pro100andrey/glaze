import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:test/test.dart';

/// Synthetic stateful test lexer supporting `/* ... */` multiline block
/// comments and `skipLine` tracking.
final class _BlockTestLexer extends Lexer {
  const _BlockTestLexer();

  static const _inBlock = 1;

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      _scan(s, state, skip: false);

  @override
  StateId skipLine(TokenScanner s, StateId state) =>
      _scan(s, state, skip: true);

  StateId _scan(TokenScanner s, StateId state, {required bool skip}) {
    var mode = state.id;
    while (!s.atEnd) {
      if (mode == _inBlock) {
        final close = s.indexOf('*/');
        if (close < 0) {
          s.emitRest(TokenKind.comment);
          return const StateId(_inBlock);
        }
        s.emit(TokenKind.comment, close + 2);
        mode = 0;
      } else if (s.startsWith('/*')) {
        final close = s.indexFrom('*/', s.pos + 2);
        if (close < 0) {
          s.emitRest(TokenKind.comment);
          return const StateId(_inBlock);
        }
        s.emit(TokenKind.comment, close + 2);
      } else if (isIdentStartUnit(s.current)) {
        final end = s.scanIdentifier();
        if (skip) {
          s.emit(TokenKind.plain, end);
        } else {
          s.emit(TokenKind.keyword, end);
        }
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return StateId(mode);
  }
}

const _testLanguage = Language(name: 'blocktest', lexer: _BlockTestLexer());

void main() {
  group('Highlighted', () {
    test(
      'handles empty, CRLF, trailing LF, and Isolate.run transfer',
      () async {
        final empty = _testLanguage.highlight('');
        expect(empty.lineCount, 1);
        expect(empty.runCount, 0);
        expect(empty.lineText(0), '');
        expect(empty.runsOf(0), isEmpty);

        const sample = 'alpha /* open\r\nstill comment */\nbeta\n';
        final snap = _testLanguage.highlight(sample);
        expect(snap.lineCount, 4);
        expect(snap.lineText(0), 'alpha /* open');
        expect(snap.lineText(1), 'still comment */');
        expect(snap.lineText(2), 'beta');
        expect(snap.lineText(3), '');

        // forEachRun skips TokenKind.plain by default.
        final nonPlain = <TokenRun>[];
        snap.forEachRun(
          0,
          (start, end, kind) =>
              nonPlain.add((start: start, end: end, kind: kind)),
        );
        expect(nonPlain, [
          (start: 0, end: 5, kind: TokenKind.keyword),
          (start: 6, end: 13, kind: TokenKind.comment),
        ]);
        expect(snap.runsOf(0, includePlain: true).length, 3);

        // Isolate transfer preserves all flat arrays.
        final transferred = await Isolate.run(() => snap);
        expect(transferred.lineCount, snap.lineCount);
        expect(transferred.runCount, snap.runCount);
        expect(transferred.lineEquals(0, snap, 0), isTrue);
        expect(transferred.lineEquals(0, snap, 2), isFalse);
        expect(transferred.runsOf(1), snap.runsOf(1));
      },
    );

    test('scans pure-ASCII UTF-8 with zero string allocation', () {
      final ascii = List.generate(1000, (i) => 'word$i /* $i */').join('\n');
      final bytes = utf8.encode(ascii);
      final snap = _testLanguage.highlightUtf8(bytes);
      final fromStr = _testLanguage.highlight(ascii);
      expect(snap.isAsciiBytesBacked, isTrue);
      expect(snap.lineCount, fromStr.lineCount);
      expect(snap.runCount, fromStr.runCount);
      for (var i = 0; i < snap.lineCount; i++) {
        expect(snap.lineEquals(i, fromStr, i), isTrue);
        expect(snap.runsOf(i), fromStr.runsOf(i));
      }
      // Accessing source materializes lazily.
      expect(snap.source, ascii);
      expect(snap.isAsciiBytesBacked, isFalse);

      // Non-ASCII UTF-8 decodes once and highlights identically.
      final unicodeBytes = utf8.encode('привет /* comment */\nмир');
      final uni = _testLanguage.highlightUtf8(unicodeBytes);
      expect(uni.isAsciiBytesBacked, isFalse);
      expect(uni.lineText(0), 'привет /* comment */');
      expect(uni.runsOf(0), [
        (start: 0, end: 6, kind: TokenKind.keyword),
        (start: 7, end: 20, kind: TokenKind.comment),
      ]);
    });
  });

  group('Highlighter', () {
    test('matches Highlighted line-for-line and streams via walk', () {
      final text = List.generate(
        200,
        (i) => i % 25 == 0
            ? 'line$i /* start'
            : i % 25 == 3
            ? 'end */ tail$i'
            : 'mid$i value',
      ).join('\n');
      final batch = _testLanguage.highlight(text);
      final inc = Highlighter.fromString(_testLanguage, text);
      for (var i = 0; i < batch.lineCount; i++) {
        expect(inc.tokens(i), batch.lineTokens(i).toTokens(batch.lineText(i)));
      }
      expect(inc.linesSliced, 0);

      var walked = 0;
      inc.walk(50, 150, (line, tokens) {
        expect(
          tokens.toTokens(batch.lineText(line)),
          batch.lineTokens(line).toTokens(batch.lineText(line)),
        );
        walked++;
      });
      expect(walked, 100);
      // Sequential reads from line 0 learn every crossed checkpoint.
      expect(inc.isCaughtUp, isTrue);
      expect(inc.catchUp(10), isTrue);
      expect(inc.isCaughtUp, isTrue);
      expect(inc.retainedBytes, greaterThan(0));
    });

    test('a short source keeps no more than its tokens take', () {
      // the first token buffer starts at 1 KB and the second is made when the
      // first is full, so a view of many small snippets stays small
      final h = Highlighter(
        dartLanguage,
        SourceDocument.fromString('final x = 1;'),
        cachedLines: 64,
      )..lineTokens(0);
      expect(h.retainedBytes, lessThan(4096));
    });

    test('tokens stay as they are when their buffer grows and rotates', () {
      final text = List.generate(
        6000,
        (i) => 'final a$i = f($i, "s$i"); // $i',
      ).join('\n');
      final batch = dartLanguage.highlight(text);
      final h = Highlighter.fromString(dartLanguage, text);
      final first = h.lineTokens(0);
      // forward through every size of the buffer and the first rotations,
      // then back over lines of the warm one
      for (final from in [0, 5900, 0]) {
        for (var i = from; i < from + 100; i++) {
          expect(
            h.lineTokens(i).toTokens(h.line(i)),
            batch.lineTokens(i).toTokens(batch.lineText(i)),
          );
        }
      }
      for (var i = 0; i < 700; i++) {
        final tokens = h.lineTokens(i).toTokens(h.line(i));
        expect(tokens, batch.lineTokens(i).toTokens(batch.lineText(i)));
        if (i == 60) {
          expect(
            first.toTokens(h.line(0)),
            batch.lineTokens(0).toTokens(batch.lineText(0)),
          );
        }
      }
    });

    test('speculates on long jumps and notifies onCorrected when wrong', () {
      final lines = List.generate(1000, (i) => 'item$i');
      // Open a block comment early so root-state speculation far ahead fails.
      lines[10] = '/* open comment';
      lines[950] = 'close */ after';
      final text = lines.join('\n');
      final corrections = <(int, int)>[];
      final h = Highlighter(
        _testLanguage,
        SourceDocument.fromString(text),
        onCorrected: (start, end) => corrections.add((start, end)),
      );
      // Jumping past speculateAfter (8 * 64 = 512) guesses root state.
      final guessed = h.tokens(900);
      expect(guessed.first.kind, TokenKind.keyword);
      expect(h.isCaughtUp, isFalse);

      // Catch up with skipLine until all checkpoints are verified.
      while (!h.isCaughtUp) {
        h.catchUp(2);
      }
      expect(corrections, isNotEmpty);
      expect(h.corrections, corrections.length);
      expect(h.tokens(900).single.kind, TokenKind.comment);
    });

    test('promotes warm slab entries across ping-pong rotation', () {
      // Each line has ~20 tokens, so ~410 lines fill an 8192-word slab.
      final denseLine = List.generate(10, (j) => 'id$j').join(' ');
      final lines = List.generate(1000, (i) => '$denseLine line$i');
      final h = Highlighter.fromString(_testLanguage, lines.join('\n'));
      // Cache lines 0..9 in active slab.
      for (var i = 0; i < 10; i++) {
        h.lineTokens(i);
      }
      final beforeArena = h.lineTokens(0).arena;
      // Fill active slab enough to trigger a flip so lines 0..9 move to warm.
      for (var i = 10; i < 480; i++) {
        h.lineTokens(i);
      }
      // Accessing line 0 hits the warm slab and promotes it into the new slab.
      final promoted = h.lineTokens(0);
      expect(identical(promoted.arena, beforeArena), isFalse);
      expect(promoted.count, 21);
      expect(
        h.lineTokens(0).toTokens(lines[0]),
        _testLanguage.highlight(lines[0]).lineTokens(0).toTokens(lines[0]),
      );
    });

    test('tracks EditableSourceDocument edits and converges at barrier', () {
      final initial = List.generate(300, (i) => 'tok$i').join('\n');
      final doc = EditableSourceDocument(initial);
      final h = Highlighter(_testLanguage, doc);
      expect(h.catchUp(100), isTrue);

      // Insert a block comment opening at line 0 and closing at line 5.
      doc.insert(0, '/* ');
      final closeAt = doc.lineStart(5);
      doc.insert(closeAt, ' */ ');
      final expected = _testLanguage.highlight(doc.text);
      for (var i = 0; i < doc.lineCount; i++) {
        expect(h.tokens(i), expected.lineTokens(i).toTokens(doc.line(i)));
      }
      expect(h.linesSliced, 0);

      // Replace lines on an immutable highlighter copy path.
      final h2 = Highlighter.fromString(_testLanguage, initial)
        ..replaceLines(10, 12, ['/* open', 'close */ done']);
      final expected2 = _testLanguage.highlight(
        [for (var i = 0; i < h2.lineCount; i++) h2.line(i)].join('\n'),
      );
      for (var i = 0; i < h2.lineCount; i++) {
        expect(h2.tokens(i), expected2.lineTokens(i).toTokens(h2.line(i)));
      }
      h.dispose();
    });

    test('scans ASCII UTF-8 SourceDocument with zero materialized lines', () {
      final text = List.generate(500, (i) => 'fn$i /* ok */').join('\n');
      final doc = SourceDocument.fromUtf8(
        Uint8List.fromList(utf8.encode(text)),
      );
      final h = Highlighter(_testLanguage, doc);
      expect(h.catchUp(100), isTrue);
      for (var i = 0; i < doc.lineCount; i++) {
        expect(h.lineTokens(i).count, 3);
      }
      expect(doc.linesMade, 0);
      expect(h.linesSliced, 0);
    });

    test('lineTokenCount and forEachLineRun match LineTokens', () {
      const sample = 'alpha /* c */\nbeta\n\ngamma';
      final h = Highlighter.fromString(_testLanguage, sample);
      for (var i = 0; i < h.lineCount; i++) {
        final view = h.lineTokens(i);
        expect(h.lineTokenCount(i), view.count);
        final runs = <TokenRun>[];
        h.forEachLineRun(
          i,
          (start, end, kind) => runs.add((start: start, end: end, kind: kind)),
        );
        final expected = <TokenRun>[];
        view.forEachRun(
          h.lineLength(i),
          (start, end, kind) =>
              expected.add((start: start, end: end, kind: kind)),
        );
        expect(runs, expected);

        final withPlain = <TokenRun>[];
        h.forEachLineRun(
          i,
          (start, end, kind) =>
              withPlain.add((start: start, end: end, kind: kind)),
          includePlain: true,
        );
        final expectedPlain = <TokenRun>[];
        view.forEachRun(
          h.lineLength(i),
          (start, end, kind) =>
              expectedPlain.add((start: start, end: end, kind: kind)),
          includePlain: true,
        );
        expect(withPlain, expectedPlain);
      }
    });

    test('converges state across interleaved edits and jumps', () {
      final lines = List.generate(120, (i) => 'tok$i');
      final doc = EditableSourceDocument(lines.join('\n'));
      final h = Highlighter(_testLanguage, doc)..catchUp(100);
      for (var i = 0; i < 60; i++) {
        h.lineTokenCount(i);
      }

      // Single-line edit toggling a comment open and then closing it.
      doc
        ..replaceRange(0, 1, '/')
        ..replaceRange(1, 2, '*');
      final expectedOpen = _testLanguage.highlight(doc.text);
      for (var i = 0; i < 60; i++) {
        expect(
          h.tokens(i),
          expectedOpen.lineTokens(i).toTokens(doc.line(i)),
        );
      }

      // Jump edit inside cached range and edit another line before reading.
      doc.replaceRange(doc.lineStart(5), doc.lineStart(5) + 2, '*/');
      doc.replaceRange(doc.lineStart(12), doc.lineStart(12) + 1, 'x');
      final expectedClosed = _testLanguage.highlight(doc.text);
      for (var i = 0; i < 60; i++) {
        expect(
          h.tokens(i),
          expectedClosed.lineTokens(i).toTokens(doc.line(i)),
        );
      }

      // Multi-line edit shifts lines below edit point.
      doc.replaceRange(doc.lineStart(2), doc.lineStart(2), 'added\n');
      final expectedShift = _testLanguage.highlight(doc.text);
      for (var i = 0; i < 40; i++) {
        expect(
          h.tokens(i),
          expectedShift.lineTokens(i).toTokens(doc.line(i)),
        );
      }
      h.dispose();
    });

    test('restores isCaughtUp in O(1) and unsticks _unverifiedFrom', () {
      final lines = List.generate(220, (i) => 'tok$i');
      final doc = EditableSourceDocument(lines.join('\n'));
      final h = Highlighter(_testLanguage, doc)..catchUp(100);
      expect(h.isCaughtUp, isTrue);
      // Warm line 10 and line 180, intentionally leaving line 11 uncached.
      h
        ..lineTokenCount(10)
        ..lineTokenCount(180);

      // (a) Single-line edit preserving endState restores isCaughtUp.
      final start10 = doc.lineStart(10);
      doc.replaceRange(start10, start10 + 1, 'x');
      expect(h.isCaughtUp, isFalse);
      h.lineTokenCount(10);
      expect(h.isCaughtUp, isTrue);
      // Line 180 stays readable and accurate.
      expect(
        h.tokens(180),
        _testLanguage
            .highlight(doc.text)
            .lineTokens(180)
            .toTokens(doc.line(180)),
      );

      // (b) Editing line 10 to open a comment when line 11 is NOT cached.
      doc.replaceRange(start10, start10 + 2, '/*');
      final expected = _testLanguage.highlight(doc.text);
      expect(h.tokens(180), expected.lineTokens(180).toTokens(doc.line(180)));
      for (var i = 10; i <= 25; i++) {
        expect(h.tokens(i), expected.lineTokens(i).toTokens(doc.line(i)));
      }
      h.dispose();
    });

    test('supports external CFamilyLexer subclass via public API', () {
      const zigLang = Language(name: 'zigdemo', lexer: _ZigDemoLexer());
      final snap = zigLang.highlight('const x = 1; // hi\n');
      final runs = snap.runsOf(0);
      expect(runs.first.kind, TokenKind.keyword);
      expect(runs.last.kind, TokenKind.comment);
    });

    test('visitLineRuns clips horizontally and matches multi-level embed', () {
      const md = '```html\n<div>\n<script>const x = 1;</script>\n</div>\n```\n';
      final snap = markdownLanguage.highlight(md);
      final h = Highlighter.fromString(markdownLanguage, md);
      for (var i = 0; i < snap.lineCount; i++) {
        final sRuns = <TokenRun>[];
        final hRuns = <TokenRun>[];
        snap.visitLineRuns(i, sRuns, _collectRun, includePlain: true);
        h.visitLineRuns(i, hRuns, _collectRun, includePlain: true);
        expect(hRuns, sRuns);

        final sClip = <TokenRun>[];
        final hClip = <TokenRun>[];
        snap.visitLineRuns(
          i,
          sClip,
          _collectRun,
          startCol: 2,
          endCol: 14,
          includePlain: true,
        );
        h.visitLineRuns(
          i,
          hClip,
          _collectRun,
          startCol: 2,
          endCol: 14,
          includePlain: true,
        );
        expect(hClip, sClip);
      }
    });
  });
}

void _collectRun(
  List<TokenRun> out,
  int start,
  int end,
  TokenKind kind,
) {
  out.add((start: start, end: end, kind: kind));
}

final _zigDemoWords = WordTable.combine([
  (const ['const', 'var', 'fn', 'return'], wordKeyword),
  (const ['u32', 'i32', 'bool'], wordType),
]);

final class _ZigDemoLexer extends CFamilyLexer {
  const _ZigDemoLexer() : super(charLiterals: true);

  @override
  WordTable get words => _zigDemoWords;
}
