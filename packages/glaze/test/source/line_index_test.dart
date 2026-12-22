/// Tests for the line-start indexers.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:glaze/src/source/line_index.dart';
import 'package:test/test.dart';

/// Plain reference for [indexUtf8Lines].
(List<int>, bool) _reference(Uint8List bytes) => (
  [
    0,
    for (var i = 0; i < bytes.length; i++)
      if (bytes[i] == 0x0A) i + 1,
    bytes.length + 1,
  ],
  bytes.every((byte) => byte < 0x80),
);

void main() {
  test('indexUtf8Lines agrees with a byte loop at every alignment', () {
    final r = Random(7);
    // Values next to a line feed, a zero byte, and the sign bit are where word
    // arithmetic can go wrong.
    const units = [0, 1, 9, 0x0A, 0x0A, 0x0B, 0x61, 0x7F, 0x8A, 0x80, 0xFF];
    for (var run = 0; run < 6000; run++) {
      final ascii = run.isEven;
      final backing = Uint8List.fromList([
        for (var i = 0; i < 48; i++) units[r.nextInt(ascii ? 8 : units.length)],
      ]);
      final from = r.nextInt(9);
      final to = from + r.nextInt(backing.length - from + 1);
      final bytes = Uint8List.sublistView(backing, from, to);
      final (starts, isAscii) = _reference(bytes);
      final (gotStarts, gotAscii) = indexUtf8Lines(bytes);
      expect(gotStarts, starts);
      expect(gotAscii, isAscii);
      final (abortStarts, abortAscii) = indexUtf8Lines(
        bytes,
        abortOnNonAscii: true,
      );
      expect(abortAscii, isAscii);
      expect(abortStarts, isAscii ? starts : isEmpty);
    }
  });

  test('indexUtf8Lines grows its buffer for many short lines', () {
    final bytes = Uint8List(5000)..fillRange(0, 5000, 0x0A);
    final (starts, isAscii) = indexUtf8Lines(bytes);
    expect(starts, hasLength(5002));
    expect((starts[1], starts[5000], starts[5001]), (1, 5000, 5001));
    expect(isAscii, isTrue);
  });

  test('indexStringLines finds the same lines', () {
    expect(indexStringLines(''), [0, 1]);
    expect(indexStringLines('a\n\né\n'), [0, 2, 3, 5, 6]);
    expect(indexStringLines('\n' * 5000), hasLength(5002));
  });
}
