import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:glaze/src/source/checkpoints.dart';
import 'package:glaze/src/source/clock_cache.dart';
import 'package:test/test.dart';

void main() {
  group('ClockLineCache', () {
    test('retains recently hit entries and evicts cold ones', () {
      final cache = ClockLineCache(4)
        ..put(0, 'a')
        ..put(1, 'b')
        ..put(2, 'c')
        ..put(3, 'd');
      expect(cache.get(0), 'a');
      expect(cache.peek(1), 'b');
      // All 4 ways start with ref=1, so the first eviction sweeps all bits to
      // 0 and evicts hand=0 (key 0), leaving hand at 1.
      cache.put(4, 'e');
      expect(cache.get(0), isNull);
      expect(cache.get(4), 'e');
      // Refresh key 1 (at the Clock hand); key 2 stays cold and is evicted.
      expect(cache.get(1), 'b');
      cache.put(5, 'f');
      expect(cache.get(1), 'b');
      expect(cache.get(2), isNull);
      expect(cache.get(5), 'f');
      cache.clear();
      expect(cache.get(1), isNull);
    });

    test('allocates lazily and grows up to capacity', () {
      final cache = ClockLineCache(64);
      expect(cache.capacity, 64);
      expect(cache.retainedBytes, 0);
      expect(cache.get(0), isNull);
      for (var i = 0; i < 40; i++) {
        cache.put(i, 'line$i');
      }
      for (var i = 0; i < 40; i++) {
        expect(cache.get(i), 'line$i');
      }
      expect(cache.retainedBytes, greaterThan(0));
    });

    test('invalidateEdit preserves untouched lines across edits', () {
      final cache = ClockLineCache(16)
        ..put(0, 'l0')
        ..put(1, 'l1')
        ..put(2, 'l2')
        ..put(3, 'l3')
        ..put(4, 'l4')
        ..invalidateEdit(2, 3, 1);
      expect(cache.get(0), 'l0');
      expect(cache.get(1), 'l1');
      expect(cache.get(2), isNull);
      expect(cache.get(3), 'l3');
      expect(cache.get(4), 'l4');

      cache.invalidateEdit(3, 4, 2);
      expect(cache.get(0), 'l0');
      expect(cache.get(1), 'l1');
      expect(cache.get(3), isNull);
      expect(cache.get(4), isNull);
    });
  });

  group('SourceDocument', () {
    test('feeds 10,000 ASCII UTF-8 lines with zero string allocations', () {
      final text = List.generate(10000, (i) => 'final x$i = $i;').join('\n');
      final doc = SourceDocument.fromUtf8(utf8.encode(text));
      final scanner = TokenScanner('');
      expect(doc.isAscii, isTrue);
      expect(doc.lineCount, 10000);
      for (var i = 0; i < doc.lineCount; i++) {
        doc.feedScanner(scanner, i, first: i == 0);
        expect(scanner.length, 'final x$i = $i;'.length);
      }
      expect(doc.linesMade, 0);
      expect(scanner.linesSliced, 0);
    });

    test('handles CRLF, Unicode, and malformed UTF-8 sequences', () {
      final raw = [...utf8.encode('one\r\nпривет\n'), 0xFF, 0xFE, 0x0A];
      final doc = SourceDocument.fromUtf8(Uint8List.fromList(raw));
      expect(doc.isAscii, isFalse);
      expect(doc.lineCount, 4);
      expect(doc.line(0), 'one');
      expect(doc.line(1), 'привет');
      expect(doc.line(2), '\uFFFD\uFFFD');
      expect(doc.line(3), '');
      expect(doc.isAsciiLine(0), isTrue);
      expect(doc.isAsciiLine(1), isFalse);

      final scanner = TokenScanner('');
      doc.feedScanner(scanner, 0, first: true);
      expect(doc.linesMade, 4); // lines 0..3 from earlier line() calls
      doc.feedScanner(scanner, 1);
      expect(scanner.line, 'привет');
      expect(doc.linesMade, 4); // line 1 reused from Clock cache
    });

    test('compares lines and computes hashes consistently across modes', () {
      const sample = 'alpha\nbeta\ngamma\n';
      final a = SourceDocument.fromString(sample);
      final b = SourceDocument.fromUtf8(utf8.encode(sample));
      for (var i = 0; i < a.lineCount; i++) {
        expect(a.lineEquals(i, b, i), isTrue);
        expect(a.lineHash(i), b.lineHash(i));
      }
      expect(a.slice(0, 2), 'alpha\nbeta');
      expect(a.plainColumns(0, 4), 5);
    });
  });

  group('FlatCheckpoints', () {
    test('preserves shifted states on whole-interval edits', () {
      var lines = 256;
      final cp = FlatCheckpoints(64, () => lines);
      cp[0] = 0;
      cp[1] = 10;
      cp[2] = 20;
      cp[3] = 30;
      lines += 64;
      final edit = cp.edited(const LineEdit(5, 5, 64));
      expect(edit.moved, 1);
      expect(edit.head, 1);
      expect(cp[0], 0);
      expect(cp[1], -1);
      expect(cp[2], 10);
      expect(cp[3], 20);
      expect(cp[4], 30);

      lines -= 64;
      final shrink = cp.edited(const LineEdit(5, 69, 0));
      expect(shrink.moved, -1);
      expect(cp[1], 10);
      expect(cp[2], 20);
      expect(cp[3], 30);
      expect(cp[2], 20);
    });
  });

  group('EditableSourceDocument', () {
    test('zero-copy feeds untouched lines and keeps invariants over edits', () {
      final initial = List.generate(500, (i) => 'line $i content').join('\n');
      final doc = EditableSourceDocument(initial);
      final scanner = TokenScanner('');
      for (var i = 0; i < doc.lineCount; i++) {
        doc.feedScanner(scanner, i, first: i == 0);
      }
      expect(doc.linesMade, 0);

      final cp = doc.openCheckpoints();
      var mirror = initial;
      final random = Random(42);
      for (var step = 0; step < 3000; step++) {
        final len = mirror.length;
        final a = len == 0 ? 0 : random.nextInt(len + 1);
        final b = len == 0 ? 0 : min(len, a + random.nextInt(12));
        final insert = switch (random.nextInt(4)) {
          0 => '',
          1 => 'abc',
          2 => 'x\ny\nz',
          _ => '\n',
        };
        doc.replaceRange(a, b, insert);
        mirror = mirror.replaceRange(a, b, insert);
        if (step % 100 == 0) {
          doc.checkInvariants();
          expect(doc.length, mirror.length);
          expect(cp.length, doc.leafCount);
        }
      }
      doc.checkInvariants();
      expect(doc.text, mirror);
      cp.release();
    });

    test('a listener removed during an edit is not called for it', () {
      final document = EditableSourceDocument('a');
      var calls = 0;
      void second(LineEdit _) => calls++;
      document
        ..addEditListener((_) => document.removeEditListener(second))
        ..addEditListener(second)
        ..insert(0, 'b');
      expect(calls, 0);
    });

    test('feeds multi-piece ASCII edits with zero strings and falls back', () {
      final doc = EditableSourceDocument('hello world\r\nsecond');
      final s = TokenScanner('');
      doc
        ..replaceRange(0, 1, 'H')
        ..replaceRange(5, 6, '_')
        ..feedScanner(s, 0, first: true);
      expect(doc.linesMade, 0);
      expect(s.linesSliced, 0);
      expect(s.length, 'Hello_world'.length);
      expect(s.line, 'Hello_world');

      // Non-ASCII edit falls back to string materialization accurately.
      doc
        ..replaceRange(0, 1, 'Ж')
        ..feedScanner(s, 0, first: true);
      expect(doc.linesMade, 1);
      expect(s.line, 'Жello_world');
    });

    test('reclaims PieceTable tip and caches non-ASCII UTF-8 viewport', () {
      final doc = EditableSourceDocument('alpha\nbeta\ngamma');
      final before = doc.pieceCount;
      doc
        ..replaceRange(0, 1, 'A')
        ..replaceRange(0, 1, 'B')
        ..replaceRange(0, 1, 'a');
      expect(doc.text, 'alpha\nbeta\ngamma');
      expect(doc.pieceCount, lessThanOrEqualTo(before + 1));

      // Repeated Highlighter reads of a non-ASCII UTF-8 line decode it once.
      final utf8Doc = SourceDocument.fromUtf8(
        Uint8List.fromList(utf8.encode('привет мир\nвторая строка\n')),
      );
      Highlighter(dartLanguage, utf8Doc).lineTokenCount(0);
      final madeAfterFirst = utf8Doc.linesMade;
      expect(madeAfterFirst, 1);
      Highlighter(dartLanguage, utf8Doc).lineTokenCount(0);
      expect(utf8Doc.linesMade, madeAfterFirst);
      // skipTokens avoids caching during skipLine catchUp.
      final utf8Doc2 = SourceDocument.fromUtf8(
        Uint8List.fromList(utf8.encode('привет мир\nвторая строка\n')),
      );
      final skipScanner = TokenScanner('')..skipTokens = true;
      utf8Doc2.feedScanner(skipScanner, 0, first: true);
      expect(utf8Doc2.linesMade, 1);
      // Reading again with skipTokens still bypasses Clock cache.
      utf8Doc2.feedScanner(skipScanner, 0, first: true);
      expect(utf8Doc2.linesMade, 2);
    });

    test('zero-alloc lineLength/codeUnitAt/isAsciiLine across APIs', () {
      final asciiBytes = Uint8List.fromList(utf8.encode('alpha\nbeta\n'));
      final snap = dartLanguage.highlightUtf8(asciiBytes);
      expect(snap.lineLength(0), 5);
      expect(snap.codeUnitAt(0, 1), 0x6C); // 'l'
      expect(snap.isAsciiLine(0), isTrue);
      expect(snap.isAsciiBytesBacked, isTrue);

      final mixedSnap = dartLanguage.highlight('alpha\nпривет\n');
      expect(mixedSnap.isAsciiLine(0), isTrue);
      expect(mixedSnap.isAsciiLine(1), isFalse);
      expect(mixedSnap.codeUnitAt(1, 0), 'п'.codeUnitAt(0));

      final editable = EditableSourceDocument('alpha\nпривет\n')
        ..replaceRange(0, 1, 'A');
      expect(editable.codeUnitAt(0, 0), 0x41);
      expect(editable.isAsciiLine(0), isTrue);
      expect(editable.isAsciiLine(1), isFalse);

      final hl = Highlighter(dartLanguage, editable);
      expect(hl.codeUnitAt(0, 0), 0x41);
      expect(hl.isAsciiLine(0), isTrue);
      expect(hl.isAsciiLine(1), isFalse);
      hl.dispose();

      final reg = LanguageRegistry.standard;
      expect(reg.byFile('src/components/UserBadge.TSX'), tsxLanguage);
      expect(reg.byFile('types/global.d.ts'), typescriptLanguage);
      expect(reg.byFile('docker/Dockerfile.prod'), dockerfileLanguage);
      expect(reg.byFile('pkg/Makefile'), makefileLanguage);
      expect(reg.byFile('dir/'), isNull);
    });
  });
}
